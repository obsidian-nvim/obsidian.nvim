local h = dofile "tests/helpers.lua"
local T, child = h.child_vault()
local eq = MiniTest.expect.equality

local fs_eq = function(a, b)
  local normalize = vim.fs.normalize
  eq(normalize(a), normalize(b))
end

T["follow wiki links"] = function()
  local files = h.mock_vault_contents(child.Obsidian.dir, {
    ["referencer.md"] = [==[

[[target]]
]==],
    ["target.md"] = "[[existing]]",
  })
  child.cmd("edit " .. files["referencer.md"])
  child.api.nvim_win_set_cursor(0, { 2, 0 })
  child.lua "vim.lsp.buf.definition()"
  h.child_wait_for_buf_name(child, files["target.md"])
  eq({ 1, 0 }, child.api.nvim_win_get_cursor(0))
end

T["definition locations contain the target URI and full section range"] = function()
  local files = h.mock_vault_contents(child.Obsidian.dir, {
    ["referencer.md"] = "[[target]]\n[[target#Heading]]\n[[#Local]]\n# Local\nbody",
    ["target.md"] = "Intro\n# Heading\nbody\n# Next\nend",
  })
  child.cmd("edit " .. files["referencer.md"])
  h.child_wait_for_lsp_client(child, "obsidian-ls")
  local function definition(line)
    return h.child_lsp_request(
      child,
      "obsidian-ls",
      "textDocument/definition",
      ([=[{
      textDocument = { uri = require("obsidian.compat").uri.from_buf(0) },
      position = { line = %d, character = 3 },
    }]=]):format(line)
    )
  end

  local top = definition(0)[1]
  fs_eq(files["target.md"], require("obsidian.compat").uri.to_fname(top.uri))
  eq({ start = { line = 0, character = 0 }, ["end"] = { line = 0, character = 0 } }, top.range)

  local section = definition(1)[1]
  fs_eq(files["target.md"], require("obsidian.compat").uri.to_fname(section.uri))
  eq({ start = { line = 1, character = 0 }, ["end"] = { line = 3, character = 0 } }, section.range)

  local local_section = definition(2)[1]
  fs_eq(files["referencer.md"], require("obsidian.compat").uri.to_fname(local_section.uri))
  eq({ start = { line = 3, character = 0 }, ["end"] = { line = 5, character = 0 } }, local_section.range)
end

T["follow wiki links with missing headings without creating a note"] = function()
  local files = h.mock_vault_contents(child.Obsidian.dir, {
    ["referencer.md"] = "[[target#missing-heading]]",
    ["target.md"] = "# Existing heading",
  })
  child.cmd("edit " .. files["referencer.md"])
  child.api.nvim_win_set_cursor(0, { 1, 0 })
  child.lua [[
    local obsidian = require "obsidian"
    _G.definition_warning = nil
    obsidian.log.warn = function(msg, ...)
      _G.definition_warning = string.format(msg, ...)
    end
    obsidian.api.confirm = function()
      error "should not prompt to create an existing note"
    end
    vim.lsp.buf.definition()
  ]]
  h.child_wait_for_buf_name(child, files["target.md"])
  eq({ 1, 0 }, child.api.nvim_win_get_cursor(0))
  eq("Link target '#missing-heading' does not exist in note 'target'", child.lua_get "_G.definition_warning")
end

T["follow wiki links with missing block IDs without creating a note"] = function()
  local files = h.mock_vault_contents(child.Obsidian.dir, {
    ["referencer.md"] = "[[target#^missing-block]]",
    ["target.md"] = "Existing paragraph",
  })
  child.cmd("edit " .. files["referencer.md"])
  child.api.nvim_win_set_cursor(0, { 1, 0 })
  child.lua [[
    local obsidian = require "obsidian"
    _G.definition_warning = nil
    obsidian.log.warn = function(msg, ...)
      _G.definition_warning = string.format(msg, ...)
    end
    obsidian.api.confirm = function()
      error "should not prompt to create an existing note"
    end
    vim.lsp.buf.definition()
  ]]
  h.child_wait_for_buf_name(child, files["target.md"])
  eq({ 1, 0 }, child.api.nvim_win_get_cursor(0))
  eq("Link target '^missing-block' does not exist in note 'target'", child.lua_get "_G.definition_warning")
end

T["follow wiki links to block IDs on list items"] = function()
  local files = h.mock_vault_contents(child.Obsidian.dir, {
    ["referencer.md"] = "[[target#^second]]",
    ["target.md"] = [==[
- first ^first
- second ^second
- third ^third
]==],
  })
  child.cmd("edit " .. files["referencer.md"])
  child.api.nvim_win_set_cursor(0, { 1, 0 })
  child.lua "vim.lsp.buf.definition()"
  h.child_wait_for_buf_name(child, files["target.md"])
  eq({ 2, 0 }, child.api.nvim_win_get_cursor(0))
end

T["only the matching section is returned for ambiguous notes"] = function()
  local files = h.mock_vault_contents(child.Obsidian.dir, {
    ["target.md"] = "# Other",
    ["sub/target.md"] = "# Parent\n## Child\ncontent",
    ["sub/source.md"] = "[[target#Parent#Child]]",
  })
  child.cmd("edit " .. files["sub/source.md"])
  child.lua "vim.lsp.buf.definition()"
  h.child_wait_for_buf_name(child, files["sub/target.md"])
  eq({ 2, 0 }, child.api.nvim_win_get_cursor(0))
end

T["follow CommonMark URI autolinks"] = function()
  local files = h.mock_vault_contents(child.Obsidian.dir, {
    ["referencer.md"] = "See <https://example.org/path>.",
  })
  child.cmd("edit " .. files["referencer.md"])
  child.api.nvim_win_set_cursor(0, { 1, 8 })
  child.lua [[
    vim.ui.open = function(uri)
      _G.opened_uri = uri
    end
    vim.lsp.buf.definition()
  ]]
  h.child_wait(child, [[return _G.opened_uri == "https://example.org/path"]], {
    desc = "URI autolink opened",
  })
end

T["follow markdown links"] = function()
  local files = h.mock_vault_contents(child.Obsidian.dir, {
    ["referencer.md"] = [==[

[target](./target.md)
]==],
    ["target.md"] = "",
  })

  child.cmd("edit " .. files["referencer.md"])
  child.api.nvim_win_set_cursor(0, { 2, 0 })
  child.lua "vim.lsp.buf.definition()"
  h.child_wait_for_buf_name(child, files["target.md"])
end

T["follow wiki links with square brackets in the target"] = function()
  local target_dir = child.Obsidian.dir / "Media DB" / "music"
  target_dir:mkdir { parents = true }
  local target = target_dir / "[LOadinG . .] (by Purynn - 2026).md"
  h.write("# target", target)
  local files = h.mock_vault_contents(child.Obsidian.dir, {
    ["referencer.md"] = "[[Media DB/music/[LOadinG . .] (by Purynn - 2026)]]",
  })

  child.cmd("edit " .. files["referencer.md"])
  child.api.nvim_win_set_cursor(0, { 1, 0 })
  child.lua "vim.lsp.buf.definition()"
  h.child_wait_for_buf_name(child, target)
end

T["follow encoded headerlinks"] = function()
  local src = [==[
## This is a heading with spaces

[`some code`](#This%20is%20a%20heading%20with%20spaces)

[[#This is a heading with spaces|`some code`]]
]==]
  local files = h.mock_vault_contents(child.Obsidian.dir, {
    ["test.md"] = src,
  })
  child.cmd("edit " .. files["test.md"])
  child.api.nvim_win_set_cursor(0, { 3, 0 })
  child.lua "vim.lsp.buf.definition()"
  eq(child.api.nvim_win_get_cursor(0), { 1, 0 })
  child.api.nvim_win_set_cursor(0, { 5, 0 })
  child.lua "vim.lsp.buf.definition()"
  eq(child.api.nvim_win_get_cursor(0), { 1, 0 })
end

T["goto footnote definition"] = function()
  local files = h.mock_vault_contents(child.Obsidian.dir, {
    ["note.md"] = [==[
some claim[^1]

more text

[^1]: the footnote
]==],
  })
  child.cmd("edit " .. files["note.md"])
  child.api.nvim_win_set_cursor(0, { 1, 11 })
  child.lua "vim.lsp.buf.definition()"
  h.wait(function()
    return vim.deep_equal(child.api.nvim_win_get_cursor(0), { 5, 0 })
  end, { desc = "cursor on footnote definition" })
end

T["footnote IDs are literal and duplicate definitions are ambiguous"] = function()
  local files = h.mock_vault_contents(child.Obsidian.dir, {
    ["note.md"] = "claim[^a#b]\n[^a#b]: one\n[^a#b]: two",
  })
  child.cmd("edit " .. files["note.md"])
  child.lua [[
    local follow = require("obsidian.lsp.handlers._definition").follow_link
    local buf = vim.api.nvim_get_current_buf()
    local ref = require("obsidian.parse.refs").parse("[^a#b]")
    local result
    local function done(_, locations) result = locations end
    require("obsidian.api").input = function() error("unexpected prompt") end
    follow(ref, done, buf)
    assert(#result == 0)
    vim.api.nvim_buf_set_lines(buf, 2, -1, false, {})
    follow(ref, done, buf)
    assert(#result == 1 and result[1].range.start.line == 1)
  ]]
end

T["goto first footnote reference from definition"] = function()
  local files = h.mock_vault_contents(child.Obsidian.dir, {
    ["note.md"] = [==[
some claim[^1]

[^1]: the footnote
]==],
  })
  child.cmd("edit " .. files["note.md"])
  child.api.nvim_win_set_cursor(0, { 3, 0 })
  child.lua "vim.lsp.buf.definition()"
  h.wait(function()
    return vim.deep_equal(child.api.nvim_win_get_cursor(0), { 1, 10 })
  end, { desc = "cursor on first footnote reference" })
end

local filetypes = require("obsidian.attachment").filetypes

local function test_ft(ext)
  local files = h.mock_vault_contents(child.Obsidian.dir, {
    ["referencer.md"] = ([==[

[target](target.%s)
]==]):format(ext),
    ["attachments/target." .. ext] = "",
  })

  child.lua [[
  _G.uri = nil
  vim.ui.open = function(uri)
    _G.uri = uri
  end
  ]]

  child.cmd("edit " .. files["referencer.md"])
  child.api.nvim_win_set_cursor(0, { 2, 0 })
  child.lua "vim.lsp.buf.definition()"
  h.child_wait(child, "return _G.uri ~= nil", { desc = "attachment URI" })
  fs_eq(tostring(child.Obsidian.dir / "attachments" / ("target." .. ext)), child.lua_get "uri")
end

T["open attachment"] = function()
  for _, ft in ipairs(filetypes) do
    if ft ~= "md" then
      test_ft(ft)
    end
  end
end

T["follow uris"] = function()
  local files = h.mock_vault_contents(child.Obsidian.dir, {
    ["referencer.md"] = ([==[

[test](file://%s/test.lua)
]==]):format(tostring(child.Obsidian.dir)),
    ["test.lua"] = "",
  })

  child.cmd("edit " .. files["referencer.md"])
  child.api.nvim_win_set_cursor(0, { 2, 0 })
  child.lua [[
  vim.ui.open = function(uri)
     _G.uri = uri
  end
  ]]
  child.lua "vim.lsp.buf.definition()"
  fs_eq(files["test.lua"], require("obsidian.compat").uri.to_fname(child.lua_get "uri"))
end

return T
