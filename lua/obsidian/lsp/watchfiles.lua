local vim_uri = require("obsidian.compat").uri
local util = require "obsidian.util"

local M = {}

local handlers = {}

---Reference updates are opt-in for a whole operation, not inferred from disk changes.
---@class obsidian.FileEventOpts
---@field update_references? boolean
---@field folder? string Destination of a folder rename.
---@field apply_edit? fun(edit: lsp.WorkspaceEdit) Delegate edits to the originating client.

---@param handler fun(events: obsidian.FileEvent[], raw_changes: obsidian.FileEvent[], opts: obsidian.FileEventOpts?)
---@return fun()
M.register_handler = function(handler)
  handlers[#handlers + 1] = handler

  return function()
    for i, fn in ipairs(handlers) do
      if fn == handler then
        table.remove(handlers, i)
        break
      end
    end
  end
end

M.reset_handlers = function()
  handlers = {}
end

---@param event table
---@return table
local function normalize_event(event)
  local normalized = vim.tbl_extend("force", {}, event)
  if normalized.uri then
    normalized.path = vim.fs.normalize(vim_uri.to_fname(normalized.uri))
  elseif normalized.path then
    normalized.path = vim.fs.normalize(normalized.path)
  end
  if normalized.old_uri then
    normalized.old_path = vim.fs.normalize(vim_uri.to_fname(normalized.old_uri))
  elseif normalized.old_path then
    normalized.old_path = vim.fs.normalize(normalized.old_path)
  end
  if normalized.new_uri then
    normalized.new_path = vim.fs.normalize(vim_uri.to_fname(normalized.new_uri))
  elseif normalized.new_path then
    normalized.new_path = vim.fs.normalize(normalized.new_path)
  end
  return normalized
end

---Plugin operations can supply paths directly, without a URI round trip.
---@alias obsidian.FileEvent lsp.FileEvent|{type: 'created'|'changed'|'deleted', path: string}|{type: 'renamed', old_path: string, new_path: string}
---@param events obsidian.FileEvent[]
---@param opts? obsidian.FileEventOpts
---@return obsidian.FileEvent[]
M.handle = function(events, opts)
  local normalized_events = {}
  for i, event in ipairs(events) do
    normalized_events[i] = normalize_event(event)
  end

  if #handlers == 0 then
    return normalized_events
  end

  local active_handlers = {}
  for i, handler in ipairs(handlers) do
    active_handlers[i] = handler
  end

  for _, handler in ipairs(active_handlers) do
    util.fire_callback("watchfiles", handler, normalized_events, events, opts)
  end

  return normalized_events
end

---Notify all disk consumers after a successful editor or plugin write.
---A filesystem watcher can arrive later, or be disabled for this workspace.
---@param path string|obsidian.Path
function M.saved(path)
  M.handle { { uri = vim_uri.from_fname(tostring(path)), type = vim.lsp.protocol.FileChangeType.Changed } }
end

return M
