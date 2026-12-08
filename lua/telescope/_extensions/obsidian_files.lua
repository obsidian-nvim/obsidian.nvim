---@diagnostic disable: unresolved-require
local Workspace = require "obsidian.workspace"

---@diagnostic disable-next-line: undefined-field
return require("telescope").register_extension {
  exports = {
    obsidian_files = function(opts)
      opts = opts or {}
      opts.cwd = Workspace.dir()
      return require("telescope.builtin").find_files(opts)
    end,
    obsidian_grep = function(opts)
      opts = opts or {}
      opts.cwd = Workspace.dir()
      return require("telescope.builtin").live_grep(opts)
    end,
  },
}
