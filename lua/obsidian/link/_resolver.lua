local Path = require "obsidian.path"
local api = require "obsidian.api"
local attachment = require "obsidian.attachment"
local parser = require "obsidian.link.parser"
local search = require "obsidian.search"
local uri = require "obsidian.uri"

local M = {}

---@param path string|obsidian.Path
---@return obsidian.Path
local function normalize_path(path)
  return Path.new(path):resolve()
end

---Resolve direct targets and return search options only for note fallbacks.
---@param location string
---@param source_path string? Path of the note containing the link.
---@return string? path
---@return obsidian.search._ResolveNoteOpts? search_opts
---@return string? query
local function resolve_direct(location, source_path)
  if uri.is_uri(location) then
    return nil
  end

  location = parser.parse(location)

  if location == "" then
    return
  end

  if attachment.is_attachment_path(location) then
    local path = attachment._resolve(location, { filename = source_path })
    if path then
      return tostring(normalize_path(path))
    end
    return nil
  end

  local current_path = source_path or vim.api.nvim_buf_get_name(0)
  local current_dir = current_path ~= "" and vim.fs.dirname(current_path) or nil
  local workspace_dir = api.resolve_workspace_dir(current_path ~= "" and current_path or nil)

  -- Prefer an exact note next to the source over a same-named note elsewhere.
  if current_dir and not Path.new(location):is_absolute() then
    local source_location = location
    if
      not vim.endswith(source_location, ".md")
      and not vim.endswith(source_location, ".qmd")
      and not vim.endswith(source_location, ".base")
    then
      source_location = source_location .. ".md"
    end
    local source_candidate = Path.new(current_dir) / source_location
    if source_candidate:is_file() then
      return tostring(normalize_path(source_candidate))
    end
  end

  return nil, { dir = workspace_dir, buf_dir = current_dir }, location
end

---@param location string
---@param source_path string? Path of the note containing the link.
---@return string?
M.resolve_path = function(location, source_path)
  local path, opts, query = resolve_direct(location, source_path)
  if opts and query then
    local notes = search.resolve_note(query, opts)
    return notes[1] and tostring(notes[1].path)
  end
  return path
end

---Return an async resolver for one document-link request. Callbacks run once on
---the main loop; as with the sync resolver, a timed-out note search is a miss.
---@param source_path string
---@return fun(location: string, callback: fun(path: string?))
M.new = function(source_path)
  local resolve_note = search._new_note_resolver()
  return function(location, callback)
    local path, opts, query = resolve_direct(location, source_path)
    if not (opts and query) then
      vim.schedule(function()
        callback(path)
      end)
      return
    end

    local done = false
    -- The note resolver schedules its result callback, so start the timer
    -- only once the search has been successfully launched.
    ---@type uv.uv_timer_t?
    local timer
    resolve_note(query, function(notes)
      if done then
        return
      end
      done = true
      if timer and not timer:is_closing() then
        timer:close()
      end
      callback(notes[1] and tostring(notes[1].path))
    end, opts)
    timer = vim.defer_fn(function()
      if not done then
        done = true
        callback(nil)
      end
    end, 1000)
  end
end

return M
