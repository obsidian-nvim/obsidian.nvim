local log = require "obsidian.log"
local picker = require "obsidian.picker"

local M = {}

---@param ws obsidian.Workspace
local function ws_label(ws)
  return string.format("%s (%s)", ws.name, tostring(ws.root))
end

---@param backend obsidian.sync.Backend
---@return fun(ws: obsidian.Workspace): string
local function get_formatter(backend)
  return backend.ws_formatter or ws_label
end

function M.setup()
  local workspaces = require("obsidian.workspace").list()
  if not workspaces or #workspaces == 0 then
    log.err "No workspaces configured."
    return
  end

  local backend = require("obsidian.sync").get_backend()
  if not backend then
    return
  end

  if #workspaces == 1 then
    backend.setup(workspaces[1])
    return
  end

  local format_item = get_formatter(backend)

  picker.select(workspaces, {
    prompt = "Select workspace to set up sync for",
    format_item = format_item,
    preview_item = function(ws)
      return picker.preview_path(ws.root)
    end,
  }, function(items)
    local ws = items[1]
    if ws then
      backend.setup(ws)
    end
  end)
end

function M.disconnect()
  local workspaces = require("obsidian.workspace").list()
  if not workspaces or #workspaces == 0 then
    log.err "No workspaces configured."
    return
  end

  local backend = require("obsidian.sync").get_backend()
  if not backend then
    return
  end

  local linked = vim.tbl_filter(function(ws)
    return backend.is_configured(ws)
  end, workspaces)

  if #linked == 0 then
    log.info "No workspaces are linked."
    return
  end

  local format_item = get_formatter(backend)

  picker.select(linked, {
    prompt = "Select workspace to unlink",
    format_item = format_item,
    preview_item = function(ws)
      return picker.preview_path(ws.root)
    end,
  }, function(items)
    local ws = items[1]
    if ws then
      backend.disconnect(ws)
    end
  end)
end

return M
