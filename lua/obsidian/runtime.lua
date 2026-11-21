local platform = require "obsidian.platform"

local M = {}

local debug_info = debug.getinfo(1, "S")
local source = debug_info and debug_info.source or nil
local plugin_dir
if source and source:sub(1, 1) == "@" then
  local dir = vim.fs.dirname
  local path = vim.fs.normalize(vim.fs.abspath(source:sub(2)), { expand_env = false })
  plugin_dir = dir(dir(dir(path)))
end

--- Get the directory containing this plugin's Lua module.
---@return string?
M.get_plugin_dir = function()
  return plugin_dir
end

--- Compatibility aliases for callers that used the original runtime OS helpers.
---@alias obsidian.runtime.OSType obsidian.platform.OSType
M.OSType = platform.OSType
M.get_os = platform.get_os

---@param name string
---@return string?
local function plugin_path(name)
  for _, path in ipairs(vim.api.nvim_list_runtime_paths()) do
    if vim.endswith(path, name) then
      return path
    end
  end
end

--- Find an installed plugin on runtimepath and report its Git revision, if available.
---@param name string
---@return { commit: string, path: string }?
function M.get_plugin_info(name)
  local path = plugin_path(name)
  if not path then
    return
  end
  local result = vim.system({ "git", "rev-parse", "HEAD" }, { cwd = path }):wait(1000)
  return { path = path, commit = result.code == 0 and vim.trim(result.stdout or "") or "unknown" }
end

--- Get the bundled docs directory from the plugin's runtimepath entry.
---@return obsidian.Path?
function M.docs_dir()
  local info = M.get_plugin_info "obsidian.nvim"
  if info then
    return require("obsidian.path").new(info.path) / "docs"
  end
end

return M
