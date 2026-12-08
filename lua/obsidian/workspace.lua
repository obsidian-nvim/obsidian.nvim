local Path = require "obsidian.path"
local log = require "obsidian.log"
local fs_util = require "obsidian.util.fs"

---@type obsidian.Workspace?
local current
---@type obsidian.Workspace[]
local configured = {}

---@class obsidian.workspace.WorkspaceSpec
---
---@field path? string|obsidian.Path|(fun(): string|obsidian.Path|nil) Workspace directory. A function is evaluated once at setup; returning nil skips this workspace.
---@field name string|?
---@field strict boolean|? If true, the workspace root will be fixed to 'path' instead of the vault root (if different).
---@field overrides obsidian.config?

--- Each workspace represents a working directory (usually an Obsidian vault) along with
--- a set of configuration options specific to the workspace.
---
--- Workspaces are a little more general than Obsidian vaults as you can have a workspace
--- outside of a vault or as a subdirectory of a vault.
---
---@toc_entry obsidian.Workspace
---
---@class obsidian.Workspace
---
---@field name string An arbitrary name for the workspace.
---@field path obsidian.Path The normalized path to the workspace.
---@field root obsidian.Path The normalized path to the vault root of the workspace. This usually matches 'path'.
---@field overrides obsidian.config|?
local Workspace = {}
Workspace.__index = Workspace

---@type obsidian.Path? Parent of the last entered note buffer.
Workspace.buf_dir = nil

--- The selected workspace, independent of the current buffer.
---@overload fun(): obsidian.Workspace
---@param optional true Return nil rather than raise if setup hasn't selected a workspace yet.
---@return obsidian.Workspace?
Workspace.current = function(optional)
  if not optional then
    assert(current, "no workspace selected")
  end
  return current
end

---@return obsidian.Workspace[]
Workspace.list = function()
  return configured
end

Workspace.__tostring = function(self)
  if self == current then
    return string.format("*[%s] @ '%s'", self.name, self.path)
  end
  return string.format("[%s] @ '%s'", self.name, self.path)
end

--- Find the vault root from a given directory.
---
--- This will traverse the directory tree upwards until a '.obsidian/' folder is found to
--- indicate the root of a vault, otherwise the given directory is used as-is.
---
---@param base_dir string|obsidian.Path
---
---@return obsidian.Path|?
local function find_vault_root(base_dir)
  local vault_indicator_folder = ".obsidian"
  base_dir = Path.new(base_dir)
  local dirs = Path.new(base_dir):parents()
  table.insert(dirs, 1, base_dir)

  for _, dir in ipairs(dirs) do
    local maybe_vault = dir / vault_indicator_folder
    if maybe_vault:is_dir() then
      return dir
    end
  end

  return nil
end

--- Create a new 'Workspace' object. This assumes the workspace already exists on the filesystem.
---
---@param spec obsidian.workspace.WorkspaceSpec|?
---
---@return obsidian.Workspace?
Workspace.new = function(spec)
  local workspace_spec = spec or {}

  local path

  if type(workspace_spec.path) == "function" then
    path = workspace_spec.path()
    if not path then
      return
    end
  else
    path = workspace_spec.path
  end

  if path == nil then
    log.warn("Skipping workspace '%s': no path configured", workspace_spec.name or "<unnamed>")
    return
  end

  ---@cast path -function
  path = vim.fs.normalize(tostring(path))
  path = Path.new(path)

  if not path:exists() then
    log.warn("Skipping workspace '%s': path does not exist: %s", workspace_spec.name or path.name or "<unnamed>", path)
    return
  end

  local self = {}
  self.path = path:resolve { strict = true }
  self.name = assert(
    workspace_spec.name or self.path.name,
    ("failed to find a valid name for workspace %s"):format(tostring(self.path))
  )
  self.overrides = workspace_spec.overrides

  if workspace_spec.strict then
    self.root = self.path
  else
    local vault_root = find_vault_root(self.path)
    if vault_root then
      self.root = vault_root
    else
      self.root = self.path
    end
  end

  return setmetatable(self, Workspace)
end

---@param ws obsidian.Workspace
local function normalize_options(ws)
  local overrides = ws.overrides or {}
  ---@cast overrides obsidian.config
  return require("obsidian.config").normalize(overrides, Obsidian._opts)
end

--- Get effective options without changing the selected workspace.
---@param ws obsidian.Workspace?
---@return obsidian.config.Internal
Workspace.options = function(ws)
  if not ws or ws == current then
    return Obsidian.opts
  end
  return normalize_options(ws)
end

--- Set the current workspace
--- 1. Transition from the outgoing workspace and publish the new options
--- 2. Make sure all the directories exists
--- 3. fire callbacks and exec autocmd event
---
---@param workspace obsidian.Workspace | string
Workspace.set = function(workspace)
  if type(workspace) == "string" then
    if current and workspace == current.name then
      log.info("Already in workspace '%s' @ '%s'", workspace, current.path)
      return
    end

    for _, ws in ipairs(configured) do
      if ws.name == workspace then
        return Workspace.set(ws)
      end
    end

    error(string.format("Workspace '%s' not found", workspace))
  end

  local dir = workspace.root
  local options = normalize_options(workspace)

  local previous_workspace = current
  local previous_sync = Obsidian.opts and Obsidian.opts.sync
  local same_root = previous_workspace and previous_workspace.root == dir
  local sync_changed = not same_root
    or not previous_sync
    or previous_sync.enabled ~= options.sync.enabled
    or previous_sync.backend ~= options.sync.backend
    or previous_sync.trigger ~= options.sync.trigger
  if sync_changed and previous_workspace and previous_sync and previous_sync.enabled then
    -- The outgoing configuration still owns its backend and any pending sync.
    local sync = require "obsidian.sync"
    if sync.is_configured(previous_workspace) then
      pcall(sync.pause, previous_workspace, { silent = true })
    end
  end

  current = workspace
  if not same_root then
    Workspace.buf_dir = nil
  end
  Obsidian.opts = options

  -- Ensure directories exist.
  dir:mkdir { parents = true }

  if options.notes_subdir ~= nil then
    (dir / options.notes_subdir):mkdir { parents = true }
  end

  if options.templates.enabled and options.templates.folder then
    local templates_dir = Path.new(options.templates.folder)
    if not templates_dir:is_absolute() then
      templates_dir = dir / templates_dir
    end
    templates_dir:mkdir { parents = true }
  end

  if options.daily_notes.enabled and options.daily_notes.folder then
    (dir / options.daily_notes.folder):mkdir { parents = true }
  end

  -- Keep process-local derived values and the persisted metadata cache aligned
  -- with the selected workspace. Buffer values reset on every switch; indexes
  -- for configured vault roots may remain warm until that root is reconfigured.
  require("obsidian.cache.volatile").reset_workspace { vaults = same_root == true }
  require("obsidian.cache").setup(options.cache, dir)

  -- Setup UI add-ons.
  if options.ui.enabled ~= false then
    require("obsidian.ui").setup(workspace, options.ui)
  end

  if sync_changed and options.sync.enabled and (options.sync.trigger or "continuous") == "continuous" then
    local sync = require "obsidian.sync"
    if sync.is_configured(workspace) then
      sync.start(workspace, { silent = true })
    end
  end

  require("obsidian.util").fire_callback("post_set_workspace", options.callbacks.post_set_workspace, workspace)

  vim.api.nvim_exec_autocmds("User", {
    pattern = "ObsidianWorkspaceSet",
    data = { workspace = workspace },
  })
end

---Resolve a directory to a workspace that it belongs to.
---
---@param dir string|obsidian.Path
---@param workspaces obsidian.Workspace[]?
---@return obsidian.Workspace?
Workspace.find = function(dir, workspaces)
  local path = tostring(Path.new(dir):resolve())
  local match
  local best_root, best_path = -1, -1
  for _, ws in ipairs(workspaces or configured) do
    local root = tostring(ws.root)
    if fs_util.is_subpath(path, root) then
      -- Workspaces can share a vault root but configure different subdirectories.
      local prefix = tostring(ws.path)
      local specificity = fs_util.is_subpath(path, prefix) and #prefix or 0
      if #root > best_root or (#root == best_root and specificity > best_path) then
        match, best_root, best_path = ws, #root, specificity
      end
    end
  end
  return match
end

--- Resolve at the start of an operation: explicit source, otherwise the current
--- note buffer, falling back to the selected workspace for non-note buffers.
---@param path string|obsidian.Path?
---@return string root Absolute, normalized workspace root.
Workspace.dir = function(path)
  if not path and vim.b.obsidian_buffer == true then
    path = vim.api.nvim_buf_get_name(0)
  end
  local ws = (path and Workspace.find(path)) or current
  return tostring(assert(ws, "no workspace selected").root)
end

--- 1. Resolve and return all the workspaces from user input specs
--- 2. Set current workspace based on cwd, or the order of specs
---@param specs obsidian.workspace.WorkspaceSpec[]
---@return obsidian.Workspace[]
Workspace.setup = function(specs)
  local workspaces = {}

  for _, spec in ipairs(specs) do
    local ws = Workspace.new(spec)
    if ws then
      table.insert(workspaces, ws)
    end
  end

  if vim.tbl_isempty(workspaces) then
    error "At least one workspace is required!\nPlease specify a valid workspace"
  end

  configured = workspaces
  local current_workspace = Workspace.find(assert(vim.uv.cwd()))

  Workspace.set(current_workspace or workspaces[1])

  return workspaces
end

--- Choose and switch to a configured workspace using the shared picker.
Workspace.pick = function()
  local picker = require "obsidian.picker"
  ---@type obsidian.picker.Entry[]
  local items = {}
  for _, ws in ipairs(configured) do
    if ws.name ~= ".obsidian.wiki" then
      items[#items + 1] = {
        user_data = ws,
        text = tostring(ws),
        filename = tostring(ws.path),
      }
    end
  end
  picker.select(items, {
    prompt = "Obsidian Workspace",
    preview_item = function(entry)
      return picker.preview_path(entry.filename)
    end,
  }, function(choices)
    local entry = choices and choices[1]
    if entry then
      Workspace.set(entry.user_data)
    end
  end)
end

return Workspace
