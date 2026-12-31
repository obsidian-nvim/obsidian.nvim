local T = MiniTest.new_set()
local eq = MiniTest.expect.equality

T["slide numbers and literal note titles survive navigation and resizing"] = function()
  local count = #vim.api.nvim_list_wins()
  require("obsidian.slides").start_presentation {
    title = "100% done",
    body_lines = function()
      return { "# One", "Body", "---", "# Two", "Body" }
    end,
  }
  eq(count + 2, #vim.api.nvim_list_wins())
  eq("%=1 / 2 | 100%% done", vim.wo.statusline)
  vim.cmd.normal "n"
  vim.api.nvim_exec_autocmds("VimResized", {})
  eq("%=2 / 2 | 100%% done", vim.wo.statusline)
  vim.cmd.normal "q"
  eq(count, #vim.api.nvim_list_wins())
end

return T
