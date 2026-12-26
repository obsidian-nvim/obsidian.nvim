local h = dofile "tests/helpers.lua"
local T, child = h.child_vault()
local eq = MiniTest.expect.equality

T["move_note saves moved buffer without E13"] = function()
  local folder = child.Obsidian.dir / "folder"
  folder:mkdir()
  local dest = tostring(folder / "note.md")
  local files = h.mock_vault_contents(child.Obsidian.dir, {
    ["note.md"] = "original",
  })

  child.cmd("edit " .. vim.fn.fnameescape(files["note.md"]))
  child.api.nvim_buf_set_lines(0, 0, -1, false, { "changed" })

  child.lua(([[
    vim.b.obsidian_buffer = true
    local picker = require "obsidian.picker"
    picker.select = function(_, _, on_choice)
      on_choice { { filename = %q, text = "folder/" } }
    end
    require("obsidian.actions").move_note()
  ]]):format(tostring(folder)))

  eq(vim.fs.normalize(dest), vim.fs.normalize(child.api.nvim_buf_get_name(0)))
  eq(nil, vim.uv.fs_stat(files["note.md"]))
  assert(vim.uv.fs_stat(dest), "moved note should exist")
  eq(false, child.bo.modified)

  local line_count = child.api.nvim_buf_line_count(0)
  child.api.nvim_buf_set_lines(0, line_count, line_count, false, { "again" })
  child.lua [[
    local ok, err = pcall(vim.cmd, "write")
    assert(ok, err)
  ]]
  local lines = h.read(dest)
  eq("again", lines[#lines])
end

local function move(files, src, choice)
  local folder = child.Obsidian.dir / "Archive"
  folder:mkdir()
  child.lua [[Obsidian.opts.file.watch = false]]
  child.cmd("edit " .. vim.fn.fnameescape(files[src]))
  child.lua("choice = ...", { choice })
  -- Wait for the asynchronous search, even when there is no edit to apply.
  return h.child_await(
    child,
    [[
    Obsidian.opts.link.auto_update = choice == nil
    local prompts = {}
    require("obsidian.api").confirm = function(prompt)
      table.insert(prompts, prompt)
      return choice
    end
    require("obsidian.picker").select = function(_, _, select)
      select { { filename = tostring(Obsidian.dir / "Archive"), text = "Archive/" } }
    end
    local search = require "obsidian.search"
    local find = search.find_backlinks_async
    search.find_backlinks_async = function(note, callback, opts)
      return find(note, function(matches)
        callback(matches)
        done(prompts)
      end, opts)
    end
    require("obsidian.actions").move_note()
  ]],
    { desc = "move reference search" }
  )
end

T["move_note saves path links automatically, preserving drafts and unchanged wiki links"] = function()
  local files = h.child_mock_vault_contents(child, {
    ["Inbox/example.md"] = "example",
    ["index.md"] = "[Example](Inbox/example.md) [[Inbox/example#Heading|label]]",
    ["draft.md"] = "original",
    ["short.md"] = "[[example]]",
  })
  child.cmd("edit " .. vim.fn.fnameescape(files["short.md"]))
  local short = child.api.nvim_get_current_buf()
  child.cmd("edit " .. vim.fn.fnameescape(files["draft.md"]))
  local draft = child.api.nvim_get_current_buf()
  child.api.nvim_buf_set_lines(draft, 0, -1, false, { "draft [[Inbox/example]]" })
  eq({}, move(files, "Inbox/example.md"))
  eq({ "[Example](Archive/example.md) [[Archive/example#Heading|label]]" }, h.read(files["index.md"]))
  eq({ "draft [[Archive/example]]" }, child.api.nvim_buf_get_lines(draft, 0, -1, false))
  eq(true, child.api.nvim_get_option_value("modified", { buf = draft }))
  eq({ "original" }, h.read(files["draft.md"]))
  eq(false, child.api.nvim_get_option_value("modified", { buf = short }))
end

for _, choice in ipairs { "Yes", "No" } do
  T["move_note asks once for a move from the vault root: " .. choice] = function()
    local files = h.child_mock_vault_contents(child, {
      ["example.md"] = "example",
      ["index.md"] = "[Example](example.md) [[example]]",
    })
    eq({ "Update 1 reference(s) across 1 file(s) for renamed note 'example'?" }, move(files, "example.md", choice))
    local path = choice == "Yes" and "Archive/example.md" or "example.md"
    eq({ "[Example](" .. path .. ") [[example]]" }, h.read(files["index.md"]))
  end
end

T["move_note does not prompt for stem-only links"] = function()
  local files = h.child_mock_vault_contents(child, {
    ["Inbox/example.md"] = "example",
    ["index.md"] = "[[example]] [[example.md]]",
  })
  eq({}, move(files, "Inbox/example.md", "Yes"))
end

return T
