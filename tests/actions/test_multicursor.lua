local h = dofile "tests/helpers.lua"
local T, child = h.child_vault()
local eq = MiniTest.expect.equality

if vim.fn.has "nvim-0.13" == 0 then
  return T
end

local function open_source(lines)
  local path = tostring(child.Obsidian.dir / "source.md")
  child.fn.writefile(lines, path)
  child.cmd("edit " .. vim.fn.fnameescape(path))
  child.lua [[
    Obsidian.opts.frontmatter.enabled = false
    Obsidian.opts.note_id_func = function(title) return title end
    Obsidian.opts.checkbox.order = { " ", "x", "!" }
    local actions = require "obsidian.actions"
    vim.keymap.set({ "n", "x" }, "B", actions.toggle_checkbox)
    vim.keymap.set("n", "S", function() actions.set_checkbox("x") end)
    vim.keymap.set({ "n", "x" }, "L", "<cmd>Obsidian link_new<cr>")
  ]]
end

local function lines()
  return child.api.nvim_buf_get_lines(0, 0, -1, false)
end

T["link_new replays each cursor's Visual selection"] = function()
  open_source { "Alpha and", "Beta and" }
  child.type_keys("lQj", "viwL")
  eq({ "[[Alpha]] and", "[[Beta]] and" }, lines())
end

T["normal link_new ignores a previous selection during replay"] = function()
  open_source { "Alpha", "Beta", "Other" }
  child.type_keys("2jviw<Esc>", "gglQj", "L")
  eq({ "[[Alpha]]", "[[Beta]]", "Other" }, lines())
end

T["overlapping Visual checkbox ranges toggle each line once"] = function()
  local original = { "- [ ] one", "- [ ] two", "- [ ] three" }
  open_source(original)
  child.type_keys("Qj", "VjB")
  eq({ "- [x] one", "- [x] two", "- [x] three" }, lines())
  child.type_keys "u"
  eq(original, lines())
end

T["toggle_checkbox deduplicates rows only within one replay"] = function()
  open_source { "- [ ] one", "- [ ] two" }
  child.type_keys("lQ6l", "B")
  eq({ "- [x] one", "- [ ] two" }, lines())
  child.type_keys "B"
  eq({ "- [!] one", "- [ ] two" }, lines())
end

T["set_checkbox replays when the primary checkbox already has the requested state"] = function()
  open_source { "- [ ] one", "- [x] two" }
  child.type_keys("lQj", "S")
  eq({ "- [x] one", "- [x] two" }, lines())
end

T["set_checkbox preserves another cursor on the same row"] = function()
  open_source { "- [ ] one", "- [ ] two" }
  child.type_keys("lQ6l", "S")
  eq({ "- [x] one", "- [ ] two" }, lines())
end

return T
