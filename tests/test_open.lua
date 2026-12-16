local h = dofile "tests/helpers.lua"
local T, child = h.child_vault {
  pre_case = [[
    TestRoot = Obsidian.dir
    local vault = TestRoot / 'A+B & É'
    local notes = vault / 'Notes'
    notes:mkdir { parents = true }
    local Workspace = require 'obsidian.workspace'
    TestWorkspace = Workspace.current()
    local workspace = assert(Workspace.new { path = vault, strict = true })
    table.insert(Workspace.list(), workspace)
    Workspace.set(workspace)
    Obsidian.opts.open.func = function(uri)
      OpenedUri = uri
    end
    vim.cmd.runtime('plugin/obsidian.lua')
  ]],
  post_case = [[require('obsidian.workspace').set(TestWorkspace)]],
}
local eq = MiniTest.expect.equality

local encoded_vault = "A%2BB%20%26%20%C3%89"
local encoded_sep = vim.fn.has "win32" == 1 and "%5C" or "%2F"
local encoded_note = "Notes" .. encoded_sep .. "C%2BD%20%26%20E%3DF%25%23%C3%A9.md"

local function edit_note()
  child.lua [[
    local path = tostring(Obsidian.dir / 'Notes' / 'C+D & E=F%#é.md')
    vim.fn.writefile({ '# Title', 'body' }, path)
    vim.cmd.edit(vim.fn.fnameescape(path))
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
  ]]
end

T["encodes the vault and note as separate query values"] = function()
  edit_note()
  child.cmd "Obsidian open"
  eq("obsidian://open?file=" .. encoded_note .. "&vault=" .. encoded_vault, child.lua_get "OpenedUri")
end

T["encodes the Advanced URI path and retains the cursor line"] = function()
  edit_note()
  child.lua "Obsidian.opts.open.use_advanced_uri = true"
  child.cmd "Obsidian open"
  eq(
    "obsidian://advanced-uri?filepath=" .. encoded_note .. "&line=2&vault=" .. encoded_vault,
    child.lua_get "OpenedUri"
  )
end

T["encodes the vault when opening without a note"] = function()
  child.lua "vim.api.nvim_buf_set_name(0, tostring(TestRoot:parent() / 'outside.md'))"
  child.cmd "Obsidian open"
  eq("obsidian://open?vault=" .. encoded_vault, child.lua_get "OpenedUri")
end

return T
