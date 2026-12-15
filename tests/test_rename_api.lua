local eq = MiniTest.expect.equality
local h = dofile "tests/helpers.lua"

local T, child = h.child_vault()

local function open(contents)
  local files = h.mock_vault_contents(child.Obsidian.dir, contents)
  child.lua [[Obsidian.opts.frontmatter.enabled = false]]
  child.cmd("edit " .. files["a.md"])
  return files
end

T["block.rename applies by default"] = function()
  local files = open { ["a.md"] = "text ^old", ["b.md"] = "[[a#^old]]" }

  eq(
    true,
    h.child_await(child, [[require("obsidian.block").rename(0, "old", "new", function(err) done(err or true) end)]])
  )
  child.cmd "silent! wall"

  eq({ "text ^new" }, h.read(files["a.md"]))
  eq({ "[[a#^new]]" }, h.read(files["b.md"]))
end

T["header.rename with apply false returns the edit only"] = function()
  open { ["a.md"] = "# Old\n\nsee [[#Old]]" }

  local out = h.child_await(
    child,
    [[require("obsidian.header").rename(0, "Old", "New", { apply = false }, function(err, edit)
      done({ err = err or false, has_edit = edit ~= nil })
    end)]]
  )

  eq({ err = false, has_edit = true }, out)
  eq({ "# Old", "", "see [[#Old]]" }, child.api.nvim_buf_get_lines(0, 0, -1, false))
end

T["header.rename applies by default"] = function()
  local files = open { ["a.md"] = "# Old\n\nsee [[#Old]]" }

  eq(
    true,
    h.child_await(child, [[require("obsidian.header").rename(0, "Old", "New", function(err) done(err or true) end)]])
  )
  child.cmd "silent! wall"

  eq({ "# New", "", "see [[#New]]" }, h.read(files["a.md"]))
end

T["tag.rename applies across the vault"] = function()
  local files = open {
    ["a.md"] = "---\ntags:\n  - old\n---\n#old #old/sub",
    ["b.md"] = "#old",
  }

  eq(
    true,
    h.child_await(child, [[require("obsidian.tag").rename("old", "fresh", function(err) done(err or true) end)]])
  )
  child.cmd "silent! wall"

  eq({ "---", "tags:", "  - fresh", "---", "#fresh #fresh/sub" }, h.read(files["a.md"]))
  eq({ "#fresh" }, h.read(files["b.md"]))
end

T["tag.rename returns a non-mutating merge edit when apply is false"] = function()
  local files = open { ["a.md"] = "---\ntags: [old, new]\n---\n#old #new" }
  local result = h.child_await(
    child,
    [[
    require("obsidian.tag").rename("old", "new", { apply = false }, function(err, edit)
      assert(not err and edit)
      local before = vim.api.nvim_buf_get_lines(0, 0, -1, false)
      vim.lsp.util.apply_workspace_edit(edit, "utf-8")
      done({ before = before, after = vim.api.nvim_buf_get_lines(0, 0, -1, false) })
    end)
  ]]
  )
  eq({ "---", "tags: [old, new]", "---", "#old #new" }, result.before)
  eq({ "---", "tags: [ new]", "---", "#new #new" }, result.after)
  eq({ "---", "tags: [old, new]", "---", "#old #new" }, h.read(files["a.md"]))
end

T["tag.rename merges against unsaved buffer frontmatter"] = function()
  local files = open {
    ["a.md"] = "#old",
    ["b.md"] = "---\ntags: [old]\n---\nbody",
  }
  child.lua(
    [[
    local buf = vim.fn.bufadd(...)
    vim.fn.bufload(buf)
    vim.api.nvim_buf_set_lines(buf, 1, 2, false, { "tags: [old, new] # unsaved" })
    _G.modified_note = buf
  ]],
    { files["b.md"] }
  )
  eq(true, h.child_await(child, [[require("obsidian.tag").rename("old", "new", function(err) done(err or true) end)]]))
  eq(
    { "---", "tags: [ new] # unsaved", "---", "body" },
    child.lua_get [[vim.api.nvim_buf_get_lines(modified_note, 0, -1, false)]]
  )
  eq({ "---", "tags: [old]", "---", "body" }, h.read(files["b.md"]))
end

T["footnotes.rename applies by default"] = function()
  local files = open { ["a.md"] = "text[^1]\n\n[^1]: note" }

  eq(
    true,
    h.child_await(child, [[require("obsidian.footnotes").rename(0, "1", "src", function(err) done(err or true) end)]])
  )
  child.cmd "silent! wall"

  eq({ "text[^src]", "", "[^src]: note" }, h.read(files["a.md"]))
end

T["rename edits use UTF-8 byte offsets after multibyte characters"] = function()
  local files = open {
    ["a.md"] = "# Old\n\né🙂 ^old\né🙂 [^1] and #old\n\n[^1]: note",
    ["b.md"] = "é🙂 [[a#Old]] and [[a#^old]]",
  }

  local calls = {
    [[require("obsidian.header").rename(0, "Old", "New", { offset_encoding = "utf-16" }, function(err) done(err or true) end)]],
    [[require("obsidian.block").rename(0, "old", "new", { offset_encoding = "utf-16" }, function(err) done(err or true) end)]],
    [[require("obsidian.footnotes").rename(0, "1", "source", { offset_encoding = "utf-16" }, function(err) done(err or true) end)]],
    [[require("obsidian.tag").rename("old", "new", { offset_encoding = "utf-16" }, function(err) done(err or true) end)]],
  }
  for _, call in ipairs(calls) do
    eq(true, h.child_await(child, call))
  end
  child.cmd "silent! wall"

  eq({ "# New", "", "é🙂 ^new", "é🙂 [^source] and #new", "", "[^source]: note" }, h.read(files["a.md"]))
  eq({ "é🙂 [[a#New]] and [[a#^new]]" }, h.read(files["b.md"]))
end

T["returned rename edits use UTF-8 byte offsets"] = function()
  open { ["a.md"] = "é🙂 [^old]" }
  local result = h.child_await(
    child,
    [[
    require("obsidian.footnotes").rename(0, "old", "new", { apply = false }, function(err, edit)
      assert(not err and edit)
      local change = edit.documentChanges[1].edits[1]
      done({ start = change.range.start.character, finish = change.range["end"].character })
    end)
  ]]
  )
  eq({ start = #"é🙂 [^", finish = #"é🙂 [^old" }, result)
  eq({ "é🙂 [^old]" }, child.api.nvim_buf_get_lines(0, 0, -1, false))
end

T["note and attachment rename ignore legacy offset encoding"] = function()
  local files = open { ["a.md"] = "é🙂 [[target]] and [[image.png]]", ["target.md"] = "target" }
  h.write("image", child.Obsidian.dir / "image.png")

  eq(
    true,
    h.child_await(
      child,
      [[
    local note = require("obsidian.note").from_file(Obsidian.dir / "target.md")
    note:rename("renamed", { offset_encoding = "utf-16", update_buffers = false }, function(err) done(err or true) end)
  ]]
    )
  )
  child.cmd "silent! wall"
  eq({ "é🙂 [[renamed]] and [[image.png]]" }, h.read(files["a.md"]))

  eq(
    true,
    h.child_await(
      child,
      [[
    require("obsidian.attachment").rename("image.png", "new.png", { offset_encoding = "utf-16" }, function(err)
      done(err or true)
    end)
  ]]
    )
  )
  child.cmd "silent! wall"
  eq({ "é🙂 [[renamed]] and [[new.png]]" }, h.read(files["a.md"]))
end

T["rename without callback and apply false is refused"] = function()
  open { ["a.md"] = "text ^old" }

  h.child_await(child, [[require("obsidian.block").rename(0, "old", "new", { apply = false }); done(true)]])

  eq({ "text ^old" }, child.api.nvim_buf_get_lines(0, 0, -1, false))
end

return T
