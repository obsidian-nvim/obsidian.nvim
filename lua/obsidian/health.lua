local M = {}
local VERSION = require "obsidian.version"
local api = require "obsidian.api"
local config = require "obsidian.config"
local sync_client = require "obsidian.sync.client"
local platform = require "obsidian.platform"
local runtime = require "obsidian.runtime"

local error = vim.health.error
local info = vim.health.info
local warn = vim.health.warn
local ok = vim.health.ok

local function error_f(...)
  local t = { ... }
  local format = table.remove(t, 1)
  local str = #t == 0 and tostring(format) or string.format(tostring(format), unpack(t))
  return error(str)
end

local function warn_f(...)
  local t = { ... }
  local format = table.remove(t, 1)
  local str = #t == 0 and tostring(format) or string.format(tostring(format), unpack(t))
  return warn(str)
end

local function ok_f(...)
  local t = { ... }
  local format = table.remove(t, 1)
  local str = #t == 0 and tostring(format) or string.format(tostring(format), unpack(t))
  return ok(str)
end

---@private
---@param name string
local function start(name)
  vim.health.start(string.format("[%s]", name))
end

---@alias obsidian.DependencyInfo obsidian.health.DependencyInfo
---@class obsidian.health.DependencyInfo
---@field path string
---@field version string

---@param name string
---@return obsidian.health.DependencyInfo
local function get_exe_info(name)
  local path = vim.fn.exepath(name)
  local out = vim.trim(vim.fn.system { name, "--version" })
  local version = vim.version.parse(out)
  local version_string = version and ("%d.%d.%d"):format(version.major, version.minor, version.patch)
    or "unknown version"
  return { path = path, version = version_string, out = out }
end

local function has_executable(name, optional)
  if vim.fn.executable(name) == 1 then
    local exe = get_exe_info(name)
    ok_f("%s: %s (%s)", name, exe.version, exe.path)
    return true
  else
    if not optional then
      error(string.format("%s not found", name))
    end
    return false
  end
end

---@param executables string[]
---@return string
local function executable_list(executables)
  return "`" .. table.concat(executables, "`, `") .. "`"
end

---@param executables string[]
---@param opts? { feature?: string, hint?: string }
local function has_one_of_executable(executables, opts)
  opts = opts or {}
  local found
  local checked = {}
  for _, name in ipairs(executables) do
    if name and name ~= "" and not checked[name] then
      checked[name] = true
      if has_executable(name, true) then
        found = true
      end
    end
  end
  if found then
    return
  end

  local msg = string.format("%s requires one of: %s", opts.feature or "optional feature", executable_list(executables))
  if opts.hint then
    msg = msg .. ". " .. opts.hint
  end
  warn(msg)
end

---@param minimum string
---@param recommended string
local function neovim(minimum, recommended)
  ---@diagnostic disable-next-line: call-non-callable
  local version = tostring(vim.version())
  if vim.fn.has("nvim-" .. minimum) == 0 then
    error_f("neovim < %s (%s)", minimum, version)
  elseif vim.fn.has("nvim-" .. recommended) == 0 then
    warn_f("neovim < %s some features will not work (%s)", recommended, version)
  else
    ok_f("neovim >= %s (%s)", recommended, version)
  end
end

--- Get info about obsidian.nvim.
---@return { commit: string, path: string }?
local commit = function()
  local src_root = runtime.get_plugin_dir()
  if not src_root then
    return
  end
  local out = { path = src_root }
  local obj = vim.system({ "git", "rev-parse", "HEAD" }, { cwd = src_root }):wait(1000)
  if obj.code == 0 then
    out.commit = vim.trim(obj.stdout or "")
  else
    out.commit = "unknown"
  end
  return out
end

function M.check()
  local os = platform.get_os()
  neovim("0.11", "0.12")
  start "Version"
  local plugin_info = commit()
  ok_f("obsidian.nvim v%s (%s)", VERSION, plugin_info and plugin_info.commit or "unknown commit")

  start "Environment"
  ok_f("operating system: %s", os)

  start "Config"
  local state = Obsidian
  local setup_called = state ~= nil and state._setup_called == true
  local setup_complete = setup_called and state.opts ~= nil
  if not setup_called then
    info "setup() has not been called"
  else
    local issues = config.validate(state.opts or state._user_opts)
    if #issues > 0 then
      for _, issue in ipairs(issues) do
        error(issue)
      end
    elseif state._config_error then
      error(state._config_error)
    else
      ok "configuration passed validation"
    end
    if setup_complete then
      ok_f("dir: %s", api.resolve_workspace_dir())
    end
  end

  start "Pickers"

  local pickers = {
    { "telescope.nvim", "telescope" },
    { "fzf-lua", "fzf-lua" },
    { "mini.nvim / mini.pick", "mini.pick" },
    { "snacks.nvim", "snacks.picker" },
  }
  local found = false
  for _, picker in ipairs(pickers) do
    if pcall(require, picker[2]) then
      ok(picker[1])
      found = true
    end
  end
  if not found then
    warn "No external picker detected; the native picker is available."
  end

  start "Dependencies"
  has_executable("rg", false)

  start "Audio recorder"
  has_one_of_executable({
    "rec",
    "sox",
    "arecord",
  }, {
    feature = "audio recorder",
    hint = "Install SoX (provides `rec`/`sox`) or ALSA `arecord` to record audio notes.",
  })

  start "Image paste"
  if os == platform.OSType.Linux or os == platform.OSType.FreeBSD then
    has_one_of_executable({
      "xclip",
      "wl-paste",
    }, {
      feature = ":Obsidian paste_img",
      hint = "Use `xclip` on X11 or `wl-clipboard` (provides `wl-paste`) on Wayland.",
    })
  elseif os == platform.OSType.Darwin then
    has_one_of_executable({ "pngpaste" }, {
      feature = ":Obsidian paste_img",
      hint = "Install `pngpaste` to paste clipboard images.",
    })
    has_one_of_executable({ "convert" }, {
      feature = ":Obsidian paste_img",
      hint = "Install ImageMagick to correct pasted image gamma.",
    })
  elseif os == platform.OSType.Windows or os == platform.OSType.Wsl then
    ok_f ":Obsidian paste_img uses PowerShell clipboard support"
  else
    warn_f(":Obsidian paste_img is not implemented for %s", os)
  end

  if os == platform.OSType.Wsl then
    start "Open"
    has_one_of_executable({ "wsl-open" }, {
      feature = ":Obsidian open on WSL",
      hint = "Install `wsl-open` to open notes in the Obsidian app from WSL.",
    })
  end

  start "Sync"
  if not setup_complete then
    info "setup() has not completed; sync configuration was not checked"
  else
    local sync_opts = state.opts.sync or {}
    local backend = sync_opts.backend or "obsidian"
    ok_f("backend: %s", backend)
    if not sync_opts.enabled then
      ok "disabled; obsidian-headless CLI is only needed when sync is enabled"
    elseif backend == "obsidian" then
      local sync_executables = { "ob" }
      if sync_client.cmd and sync_client.cmd ~= "ob" then
        table.insert(sync_executables, sync_client.cmd)
      end
      has_one_of_executable(sync_executables, {
        feature = "sync (:Obsidian sync)",
        hint = "Install `obsidian-headless` (`ob`) or run the local CLI install prompt.",
      })
    else
      ok_f("custom backend: %s", backend)
    end
  end

  start "Compatibility"
  local warning = require("obsidian.lsp.util").check_completion_availability()
  if warning then
    warn_f(warning)
  end
end

return M
