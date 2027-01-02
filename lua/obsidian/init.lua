local log = require "obsidian.log"
local footnotes = require "obsidian.note.footnotes"

local obsidian = {}

obsidian.api = require "obsidian.api"
obsidian.actions = require "obsidian.actions"
obsidian.code_action = require "obsidian.lsp.handlers._code_action"
obsidian.async = require "obsidian.async"
obsidian.Client = require "obsidian.client"
obsidian.commands = require "obsidian.commands"
obsidian.config = require "obsidian.config"
obsidian.date = require "obsidian.date"
obsidian.link = require "obsidian.link"
obsidian.log = log
obsidian.img_paste = require "obsidian.img_paste"
obsidian.markdown = require "obsidian.markdown"
obsidian.note = {
  footnotes = footnotes.list,
  pick_footnote = footnotes.pick,
  create_footnote = footnotes.create,
  insert_footnote = footnotes.insert,
  rename_footnote = footnotes.rename,
}
obsidian.Note = require "obsidian.note"
obsidian.Path = require "obsidian.path"
obsidian.Picker = require "obsidian.picker"
obsidian.search = require "obsidian.search"
obsidian.templates = require "obsidian.templates"
obsidian.ui = require "obsidian.ui"
obsidian.uri = require "obsidian.uri"
obsidian.util = require "obsidian.util"
obsidian.VERSION = require "obsidian.version"
obsidian.Workspace = require "obsidian.workspace"
obsidian.yaml = require "obsidian.yaml"

---@type obsidian.client.Client |?
obsidian._client = nil

--- TODO: remove in 4.0.0

--- Get the current obsidian client.
---@return obsidian.client.Client
obsidian.get_client = function()
  ---@type obsidian.client.Client?
  local client = rawget(obsidian, "_client")
  if client == nil then
    error "Obsidian client has not been set! Did you forget to call 'setup()'?"
  end
  return client
end

obsidian.register_command = require("obsidian.commands").register
obsidian.register_lsp_command = require("obsidian.lsp.commands").register

--- Setup a new Obsidian client. This should only be called once from an Nvim session.
---
---@param user_opts obsidian.config
---
---@return obsidian.client.Client?
obsidian.setup = function(user_opts)
  -- Keep the outgoing sync configuration available until Workspace.set pauses it.
  local previous_opts = Obsidian and Obsidian.opts
  ---@class obsidian.state
  ---@field picker     obsidian.picker.Module          Picker to use.
  ---@field workspace  obsidian.Workspace       Current workspace.
  ---@field workspaces obsidian.Workspace[]     All workspaces.
  ---@field dir        obsidian.Path            Root of the vault for the current workspace.
  ---@field buf_dir    obsidian.Path?           Deprecated, read-only parent of the current named note buffer.
  ---@field opts          obsidian.config.Internal Current options.
  ---@field _opts         obsidian.config.Internal Normalized user options.
  ---@field _user_opts    obsidian.config Raw options passed to setup.
  ---@field _setup_called boolean Whether setup has been called.
  ---@field _config_error string|? Configuration error from the latest setup call.
  ---@diagnostic disable-next-line: global-in-non-module
  Obsidian = setmetatable({}, {
    __index = function(_, key)
      if key == "picker" then
        return obsidian.Picker
      elseif key == "workspace" then
        return obsidian.Workspace.current(true)
      elseif key == "workspaces" then
        return obsidian.Workspace.list()
      elseif key == "buf_dir" then
        vim.deprecate("Obsidian.buf_dir", "vim.fs.dirname(vim.api.nvim_buf_get_name(0))", "4.0.0", "obsidian.nvim")
        local name = vim.api.nvim_buf_get_name(0)
        if vim.b.obsidian_buffer == true and name ~= "" then
          return obsidian.Path.new(vim.fs.dirname(name))
        end
      elseif key == "dir" then
        local current = obsidian.Workspace.current(true)
        return current and current.root
      end
    end,
    __newindex = function(state, key, value)
      if key == "buf_dir" then
        error "Obsidian.buf_dir is read-only; pass dir to format_link() or buf_dir to resolve_note()"
      elseif key == "workspace" or key == "workspaces" or key == "dir" then
        error("Obsidian." .. key .. " is read-only; use Workspace.set() or configure workspaces in setup()")
      else
        rawset(state, key, value)
      end
    end,
  })

  Obsidian._setup_called = true
  Obsidian._user_opts = user_opts or {}

  local normalized, opts = pcall(obsidian.config.normalize, Obsidian._user_opts)
  if not normalized then
    Obsidian._config_error = tostring(opts)
    log.err("%s\n\nobsidian.nvim did not finish setup.", Obsidian._config_error)
    return
  end
  ---@cast opts obsidian.config.Internal

  Obsidian._opts = opts
  Obsidian.opts = previous_opts

  local workspaces = obsidian.Workspace.setup(opts.workspaces)

  local docs_dir = require("obsidian.interfaces.help").get_dir()

  if docs_dir then
    workspaces[#workspaces + 1] = obsidian.Workspace.new {
      path = docs_dir,
      root = docs_dir,
      strict = true,
      name = ".obsidian.wiki",
      -- TODO: override no daily and template dir once those two module get `.enabled` option
    }
  end

  local client = obsidian.Client.new() -- TODO: remove in 4.0.0

  log.set_level(Obsidian.opts.log_level)

  obsidian.Picker.get(Obsidian.opts.picker.name)

  if opts.legacy_commands then
    obsidian.commands.install_legacy()
  end

  -- Register autocmds for keymaps, options and custom callbacks
  require "obsidian.autocmds"
  require "obsidian.note.update_references"

  -- Set global client.
  obsidian._client = client

  -- experimental values don't want to expose, override in post_setup
  vim.g.obsidian_sync_on_write_debounce_ms = 2000

  obsidian.util.fire_callback("post_setup", Obsidian.opts.callbacks.post_setup)

  return client
end

return obsidian
