local h = dofile "tests/helpers.lua"
local T, child = h.child_vault()
local eq = MiniTest.expect.equality

local note = [[---
fold_startup: contents
---
Introductory prose
# One
one body
### Child
child body
#### Grandchild
grandchild body
### Bare
# Two
```
# not a heading
```
# Three
three body]]

local function open_note(text)
  local files = h.child_mock_vault_contents(child, { ["folds.md"] = text or note })
  child.lua [[Obsidian.opts.folding.enabled = true]]
  child.cmd("edit " .. vim.fn.fnameescape(files["folds.md"]))
  child.lua [[
    Folding = require "obsidian.folding"
    Actions = require "obsidian.actions"
    FoldEnds = function(...)
      return vim.tbl_map(vim.fn.foldclosedend, { ... })
    end
  ]]
end

T["outline folding is opt-in"] = function()
  local files = h.child_mock_vault_contents(child, { ["folds.md"] = note })
  child.lua [[vim.wo.foldmethod = "manual"]]
  child.cmd("edit " .. vim.fn.fnameescape(files["folds.md"]))
  eq(false, child.lua_get [[require("obsidian.folding")._configured()]])
end

T["configured folding is applied per window and keeps user overrides"] = function()
  open_note()
  eq(true, child.lua_get [[Folding._configured()]])
  local result = child.lua [[
    local first = vim.api.nvim_get_current_win()
    vim.cmd "vsplit"
    local second = vim.api.nvim_get_current_win()
    local initially_configured = Folding._configured()
    vim.wo.foldexpr = "0"
    vim.api.nvim_set_current_win(first)
    local first_is_unchanged = Folding._configured()
    vim.api.nvim_set_current_win(second)
    return { initially_configured, first_is_unchanged, vim.wo.foldexpr }
  ]]
  eq({ true, true, "0" }, result)
end

T["opening an existing note from another window configures that window"] = function()
  open_note()
  local result = child.lua [[
    local first = vim.api.nvim_get_current_win()
    local note_buf = vim.api.nvim_get_current_buf()
    vim.cmd "vnew"
    vim.wo.foldmethod = "manual"
    vim.api.nvim_set_current_buf(note_buf)
    local second_configured = Folding._configured()
    vim.wo.foldexpr = "0"
    vim.cmd "enew"
    vim.api.nvim_set_current_buf(note_buf)
    local retained = vim.wo.foldexpr
    vim.api.nvim_set_current_win(first)
    return { second_configured, retained, Folding._configured() }
  ]]
  eq({ true, "0", true }, result)
end

T["a note displayed in a non-current window gets outline folding"] = function()
  open_note()
  local result = child.lua [[
    local buf = vim.api.nvim_get_current_buf()
    vim.cmd "enew"
    vim.wo.foldmethod = "manual"
    local win = vim.api.nvim_open_win(buf, false, {
      relative = "editor", row = 1, col = 1, width = 30, height = 5,
    })
    return { vim.wo[win][0].foldmethod, vim.wo[win][0].foldexpr }
  ]]
  eq({ "expr", "v:lua.require'obsidian.folding'.foldexpr()" }, result)
end

T["workspace folding overrides are respected"] = function()
  local files = h.child_mock_vault_contents(child, { ["folds.md"] = note })
  child.lua [[
    Obsidian.workspace.overrides = { folding = { enabled = true } }
    require("obsidian.workspace").set(Obsidian.workspace)
  ]]
  child.cmd("edit " .. vim.fn.fnameescape(files["folds.md"]))
  eq(true, child.lua_get [[require("obsidian.folding")._configured()]])
end

T["configured folding ignores templates and ignored files"] = function()
  local files = h.child_mock_vault_contents(child, {
    ["ignored.md"] = note,
    ["templates/template.md"] = note,
  })
  child.lua [[
    Obsidian.opts.folding.enabled = true
    Obsidian.opts.file.ignore_filters = { "ignored.md" }
  ]]
  for _, name in ipairs { "ignored.md", "templates/template.md" } do
    child.cmd("edit " .. vim.fn.fnameescape(files[name]))
    eq(false, child.lua_get [[require("obsidian.folding")._configured()]])
  end
end

T["global cycles through roots, all headings, and all text"] = function()
  open_note()
  child.lua [[
    vim.api.nvim_win_set_cursor(0, { 10, 2 })
    Actions.fold_cycle_global()
  ]]
  eq({ 3, -1, 11, 11, 11, 11, 15, 17 }, child.lua_get [[FoldEnds(1, 4, 5, 7, 9, 11, 12, 16)]])
  eq({ 5, 0 }, child.lua_get [[vim.api.nvim_win_get_cursor(0)]])
  eq("Properties", child.lua_get [[vim.fn.foldtextresult(1)]])

  child.lua [[Actions.fold_cycle_global()]]
  eq({ 3, -1, 6, 8, 10, -1, 15, 17 }, child.lua_get [[FoldEnds(1, 4, 5, 7, 9, 11, 12, 16)]])

  child.lua [[Actions.fold_cycle_global()]]
  eq({ -1, -1, -1, -1, -1, -1, -1, -1 }, child.lua_get [[FoldEnds(1, 4, 5, 7, 9, 11, 12, 16)]])
end

T["local cycles leave folds outside the subtree alone"] = function()
  open_note()
  child.lua [[
    Folding.set_global("show_all")
    vim.cmd("12foldclose")
    vim.api.nvim_win_set_cursor(0, { 5, 2 })
    Actions.fold_cycle()
  ]]
  eq({ 11, 11, 11, 11, 15 }, child.lua_get [[FoldEnds(5, 7, 9, 11, 12)]])
  eq({ 5, 2 }, child.lua_get [[vim.api.nvim_win_get_cursor(0)]])

  child.lua [[Actions.fold_cycle()]]
  eq({ -1, -1, 10, 10, -1, 15 }, child.lua_get [[FoldEnds(5, 6, 7, 9, 11, 12)]])

  child.lua [[Actions.fold_cycle()]]
  eq({ -1, -1, -1, -1, 15 }, child.lua_get [[FoldEnds(5, 7, 9, 11, 12)]])
end

T["local cycling from contents does not change the global cycle"] = function()
  open_note()
  child.lua [[
    Folding.set_global("contents")
    vim.api.nvim_win_set_cursor(0, { 7, 0 })
    Actions.fold_cycle()
  ]]
  eq({ 6, 10, 10, 15 }, child.lua_get [[FoldEnds(5, 7, 9, 12)]])
  child.lua [[Actions.fold_cycle()]]
  eq({ 6, -1, 10, 15 }, child.lua_get [[FoldEnds(5, 7, 9, 12)]])
  child.lua [[Actions.fold_cycle()]]
  eq({ 6, -1, -1, 15 }, child.lua_get [[FoldEnds(5, 7, 9, 12)]])
  child.lua [[Actions.fold_cycle_global()]]
  eq({ -1, -1, -1, -1 }, child.lua_get [[FoldEnds(5, 7, 9, 12)]])
end

T["one local cycle closes a subtree with a short entry fold"] = function()
  open_note "# Outer\n## Parent\nbody\n### Child\nfirst\nsecond\n## Peer\nfirst\nsecond"
  child.lua [[
    vim.wo.foldminlines = 2
    Folding.set_global("show_all")
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    Actions.fold_cycle()
  ]]
  eq({ -1, 6, 6, -1 }, child.lua_get [[FoldEnds(1, 2, 4, 7)]])
  eq(2, child.lua_get [[vim.wo.foldminlines]])
end

T["local cycling toggles Properties without changing heading folds"] = function()
  open_note()
  child.lua [[
    Folding.set_global("contents")
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    Actions.fold_cycle()
  ]]
  eq({ -1, 6, 8 }, child.lua_get [[FoldEnds(1, 5, 7)]])

  child.lua [[
    vim.api.nvim_win_set_cursor(0, { 2, 4 })
    Actions.fold_cycle()
  ]]
  eq({ 3, 6, 8 }, child.lua_get [[FoldEnds(1, 5, 7)]])
  eq({ 1, 0 }, child.lua_get [[vim.api.nvim_win_get_cursor(0)]])
end

T["leaves have two states and off-heading actions do nothing"] = function()
  open_note()
  child.lua [[
    Folding.set_global("show_all")
    for _, line in ipairs({ 4, 6, 11, 14 }) do
      vim.api.nvim_win_set_cursor(0, { line, 0 })
      Actions.fold_cycle()
    end
  ]]
  eq({ -1, -1, -1 }, child.lua_get [[FoldEnds(1, 5, 12)]])

  child.lua [[
    vim.api.nvim_win_set_cursor(0, { 16, 0 })
    Actions.fold_cycle()
  ]]
  eq({ 17 }, child.lua_get [[FoldEnds(16)]])
  child.lua [[Actions.fold_cycle()]]
  eq({ -1 }, child.lua_get [[FoldEnds(16)]])
end

T["setext underlines can target a subtree but a bare heading does not fold"] = function()
  open_note [[Title
=====
body
Subtitle
--------
child body
# Peer
Bare
----]]
  child.lua [[
    Folding.set_global("contents")
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
  ]]
  eq({ 3, 6, -1, -1 }, child.lua_get [[FoldEnds(1, 4, 8, 9)]])
  child.lua [[Actions.fold_cycle()]]
  eq({ 6, 6, -1, -1 }, child.lua_get [[FoldEnds(1, 4, 8, 9)]])
  eq({ 1, 0 }, child.lua_get [[vim.api.nvim_win_get_cursor(0)]])
end

T["local cycling uses the outline after a heading edit"] = function()
  open_note [[### Root
body
#### Child
child body
# Peer
peer body]]
  child.lua [[
    Folding.set_global("overview")
  ]]
  eq({ 4, 4, 6 }, child.lua_get [[FoldEnds(1, 3, 5)]])

  child.lua [[
    Folding.set_global("show_all")
    vim.api.nvim_buf_set_lines(0, 2, 3, false, { "### Now a root" })
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    Actions.fold_cycle()
  ]]
  eq({ 2, -1, -1 }, child.lua_get [[FoldEnds(1, 3, 5)]])
end

T["first local cycle refreshes a fold missing after a body edit"] = function()
  open_note("# Initially empty\n" .. ("\n"):rep(7) .. "# Peer\npeer body")
  child.lua [[
    vim.wo.foldlevel = 99
    vim.cmd("9foldclose")
    vim.api.nvim_buf_set_lines(0, 7, 8, false, { "body far from its heading" })
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    Actions.fold_cycle()
  ]]
  eq({ 8, 10 }, child.lua_get [[FoldEnds(1, 9)]])
  child.lua [[Actions.fold_cycle()]]
  eq({ -1, 10 }, child.lua_get [[FoldEnds(1, 9)]])
end

T["opening a subtree refreshes a missing direct child fold"] = function()
  open_note("# Parent\nparent body\n## Initially empty\n" .. ("\n"):rep(7) .. "# Peer\npeer body")
  child.lua [[
    Folding.set_global("overview")
    vim.api.nvim_buf_set_lines(0, 9, 10, false, { "body far from the child heading" })
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    Actions.fold_cycle()
  ]]
  eq({ -1, 10, 12 }, child.lua_get [[FoldEnds(1, 3, 11)]])
end

T["global fold state belongs to a window and buffer"] = function()
  open_note()
  child.lua [[
    Folding.set_global("contents")
    FirstWindow = vim.api.nvim_get_current_win()
    FirstBuffer = vim.api.nvim_get_current_buf()
    vim.cmd("vsplit")
    Actions.fold_cycle_global()
  ]]
  eq({ 11 }, child.lua_get [[FoldEnds(5)]])
  child.lua [[vim.api.nvim_set_current_win(FirstWindow)]]
  eq({ 6 }, child.lua_get [[FoldEnds(5)]])

  child.lua [[
    vim.cmd("enew")
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "# Temporary", "body" })
    Folding._enable()
    Actions.fold_cycle_global()
  ]]
  eq({ 2 }, child.lua_get [[FoldEnds(1)]])
  child.lua [[
    vim.api.nvim_set_current_buf(FirstBuffer)
    Actions.fold_cycle_global()
  ]]
  eq({ -1 }, child.lua_get [[FoldEnds(5)]])
end

T["enabling folding does not change other buffers' fold options"] = function()
  open_note()
  local options = child.lua [[
    vim.wo.foldmethod = "indent"
    vim.wo.foldtext = ""
    Folding._enable()
    Folding.set_global("contents")
    vim.cmd("enew")
    return { vim.wo.foldmethod, vim.wo.foldtext }
  ]]
  eq({ "indent", "" }, options)
end

T["actions leave other folding sources alone"] = function()
  open_note()
  eq(
    { "expr", "0", false },
    child.lua [[
    vim.wo.foldexpr = "0"
    Actions.fold_cycle()
    Actions.fold_cycle_global()
    return { vim.wo.foldmethod, vim.wo.foldexpr, Folding.set_global("contents") }
  ]]
  )
end

T["smart action uses the current Markdown folding provider"] = function()
  open_note()
  eq(
    { "<cmd>lua require('obsidian.actions').fold_cycle()<cr>", "za", "za" },
    child.lua [[
      Folding.set_global("show_all")
      vim.api.nvim_win_set_cursor(0, { 5, 0 })
      local outline = Actions.smart_action()
      vim.wo.foldexpr = "0"
      local expression = Actions.smart_action()
      vim.wo.foldmethod = "syntax"
      vim.g.markdown_folding = 1
      vim.api.nvim_win_set_cursor(0, { 2, 0 })
      return { outline, expression, Actions.smart_action() }
    ]]
  )
end

return T
