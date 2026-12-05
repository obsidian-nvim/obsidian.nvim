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

---@enum obsidian.runtime.OSType
M.OSType = {
  Linux = "Linux",
  Wsl = "Wsl",
  Windows = "Windows",
  Darwin = "Darwin",
  FreeBSD = "FreeBSD",
}

---@type obsidian.runtime.OSType?
M._current_os = nil

--- Get the running operating system, distinguishing WSL from native Linux.
--- Reference: https://vi.stackexchange.com/a/2577/33116
---@return obsidian.runtime.OSType
M.get_os = function()
  if M._current_os ~= nil then
    ---@diagnostic disable-next-line: return-type-mismatch
    return M._current_os
  end

  ---@type obsidian.runtime.OSType
  local this_os
  if vim.fn.has "win32" == 1 then
    this_os = M.OSType.Windows
  else
    local uname = vim.uv.os_uname()
    if not uname then
      return M.OSType.Linux -- HACK:
    end
    local sysname = uname.sysname
    if sysname:lower() == "linux" and uname.release:lower():find("microsoft", 1, true) then
      this_os = M.OSType.Wsl
    else
      ---@cast sysname obsidian.runtime.OSType
      this_os = sysname
    end
  end

  M._current_os = this_os
  return this_os
end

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
