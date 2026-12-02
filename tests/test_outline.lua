local h = dofile "tests/helpers.lua"
local eq = MiniTest.expect.equality
local T, child = h.child_vault()
local map_outline

local function open(lines, row)
  local files = h.mock_vault_contents(child.Obsidian.dir, {
    ["outline.md"] = table.concat(lines, "\n"),
  })
  child.cmd("edit " .. vim.fn.fnameescape(files["outline.md"]))
  map_outline()
  child.api.nvim_win_set_cursor(0, { row or 1, 0 })
end

map_outline = function()
  child.lua [[
    local actions = require "obsidian.actions"
    vim.keymap.set("i", "<CR>", function() actions.outline_continue() end, { buffer = true })
    vim.keymap.set("n", "o", function() actions.outline_continue() end, { buffer = true })
    vim.keymap.set("n", "O", function() actions.outline_continue("above") end, { buffer = true })
  ]]
end

local function lines()
  return child.api.nvim_buf_get_lines(0, 0, -1, false)
end

T["no mappings are installed automatically"] = function()
  child.cmd "enew"
  child.cmd "setfiletype markdown"
  eq("", child.lua_get [[vim.fn.maparg("o", "n")]])
  eq("", child.lua_get [[vim.fn.maparg("O", "n")]])
  eq("", child.lua_get [[vim.fn.maparg("<CR>", "i")]])
end

T["actions work in regular Markdown buffers with user mappings"] = function()
  child.cmd "enew"
  child.cmd "setfiletype markdown"
  child.api.nvim_buf_set_lines(0, 0, -1, false, { "- item" })
  map_outline()

  eq(true, child.lua_get [[vim.fn.maparg("o", "n", false, true).buffer == 1]])
  child.type_keys "onew<Esc>"
  eq({ "- item", "- new" }, lines())
end

T["continue"] = MiniTest.new_set()

T["continue"]["o continues a nested bullet and enters insert mode"] = function()
  open({ "- parent", "  + child", "- sibling" }, 2)
  child.type_keys "onew<Esc>"
  eq({ "- parent", "  + child", "  + new", "- sibling" }, lines())
  child.type_keys "u"
  eq({ "- parent", "  + child", "- sibling" }, lines())
end

T["continue"]["O copies an ordered marker above and resets the task state"] = function()
  open { "2) [x] done" }
  child.type_keys "Onew<Esc>"
  eq({ "2) [ ] new", "2) [x] done" }, lines())
end

T["continue"]["CR increments an ordered checkbox and does not duplicate autoindent"] = function()
  open { "  1. [→] done" }
  child.cmd "setlocal autoindent"
  child.type_keys "A!<CR>new<Esc>"
  eq({ "  1. [→] done!", "  2. [ ] new" }, lines())
  child.type_keys "u"
  eq({ "  1. [→] done" }, lines())
end

T["continue"]["CR mid-line performs a native split"] = function()
  open { "- item" }
  child.type_keys "lli<CR><Esc>"
  eq({ "- ", "item" }, lines())
end

T["continue"]["CR on an empty checkbox leaves a plain list marker"] = function()
  open { "* [x]" }
  child.type_keys "A<CR><Esc>"
  eq({ "* ", "" }, lines())
end

T["continue"]["o on an empty bullet removes its list marker"] = function()
  open { "- " }
  child.type_keys "onew<Esc>"
  eq({ "", "new" }, lines())
end

T["continue"]["o falls back to native insertion in prose and excluded regions"] = function()
  open({ "---", "- yaml", "---", "", "```", "- code", "```", "", "text" }, 2)
  child.type_keys "onew<Esc>"
  child.api.nvim_win_set_cursor(0, { 7, 0 })
  child.type_keys "onew<Esc>"
  child.api.nvim_win_set_cursor(0, { 11, 0 })
  child.type_keys "onew<Esc>"
  eq({ "---", "- yaml", "new", "---", "", "```", "- code", "new", "```", "", "text", "new" }, lines())
end

T["continue"]["a counted o uses native insertion"] = function()
  open { "- item" }
  child.type_keys "2onew<Esc>"
  eq({ "- item", "new", "new" }, lines())
end

return T
