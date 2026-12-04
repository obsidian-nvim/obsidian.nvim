local Path = require "obsidian.path"
local Note = require "obsidian.note"
local resolvers = require "obsidian.resolvers"
local date = require "obsidian.date"
local Workspace = require "obsidian.workspace"
local M = {}

---@class obsidian.daily.DailyOpts
---@field offset? integer Offset in days from today (e.g. -1 for yesterday,
---@field date? integer|? Specific date as a timestamp (overrides offset)
---@field load? obsidian.note.LoadOpts|? Options to pass to Note.get when loading an existing note
---@field dir? string|obsidian.Path Override the workspace root, retaining its daily settings
---@field workspace? obsidian.Workspace Source note's workspace, defaults to the selected one.

--- Get the path to a daily note using the given or selected workspace's settings.
---
---@param datetime integer|?
---@param dir string|obsidian.Path|? Override the workspace root.
---@param workspace? obsidian.Workspace
---@return obsidian.Path, string (Path, ID) The path and ID of the note.
M.daily_note_path = function(datetime, dir, workspace)
  datetime = datetime or os.time()
  local path = Path.new(dir or (workspace or Workspace.current()).root):resolve()
  local options = Workspace.options(workspace)

  if options.daily_notes.folder ~= nil then
    path = Path.new(vim.fs.joinpath(tostring(path), options.daily_notes.folder))
  elseif options.notes_subdir ~= nil then
    path = Path.new(vim.fs.joinpath(tostring(path), options.notes_subdir))
  end

  local date_format = assert(options.daily_notes.date_format, "daily notes date_format is required")
  local id = tostring(date.format(datetime, date_format, options.daily_notes.start_of_week))

  path = Path.new(vim.fs.joinpath(tostring(path), id .. ".md"))

  -- ID may contain additional path components, so make sure we use the stem.
  id = path.stem

  return path, id
end

--- Load (or build in-memory) the daily note for `datetime`.
---
--- Reuse a loaded note or read it from disk. Build missing notes in memory
--- without writing them.
---
---@param datetime integer
---@param opts obsidian.daily.DailyOpts?
---
---@return obsidian.Note
---
local _daily = function(datetime, opts)
  opts = opts or {}

  local path, id = M.daily_note_path(datetime, opts.dir, opts.workspace)
  local options = Workspace.options(opts.workspace)

  ---@type string|?
  local alias
  if options.daily_notes.alias_format ~= nil then
    alias = tostring(date.format(datetime, options.daily_notes.alias_format, options.daily_notes.start_of_week))
  end

  ---@type obsidian.Note
  local note
  if require("obsidian._source").exists(path) then
    note = Note.get(path, opts.load)
  else
    note = Note.create {
      id = id,
      verbatim = true,
      aliases = {},
      tags = options.daily_notes.default_tags or {},
      dir = path:parent(),
      source_path = opts.workspace and opts.workspace.path,
      template = options.daily_notes.template,
      scope = "daily",
    }

    if alias then
      note:add_alias(alias)
    end
  end

  return note
end

---Open a daily note, creating it only if there is no existing file or draft.
---@param note obsidian.Note
M.open = function(note)
  if not note.bufnr and not note:exists() then
    note:write()
  end
  note:open()
end

--- Open (or create) the daily note for today.
---
---@return obsidian.Note
M.today = function()
  return _daily(os.time(), {})
end

--- Open (or create) the daily note from the last day.
---
---@return obsidian.Note
M.yesterday = function()
  local now = os.time()
  local yesterday

  if Obsidian.opts.daily_notes.workdays_only then
    yesterday = date.working_day_before(now)
  else
    yesterday = date.previous_day(now)
  end

  return _daily(yesterday, {})
end

--- Open (or create) the daily note for the next day.
---
---@return obsidian.Note
M.tomorrow = function()
  local now = os.time()
  local tomorrow

  if Obsidian.opts.daily_notes.workdays_only then
    tomorrow = date.working_day_after(now)
  else
    tomorrow = date.next_day(now)
  end

  return _daily(tomorrow, {})
end

--- Open (or create) the daily note for today + `offset_days`.
---
---@param opts obsidian.daily.DailyOpts|?
---
---@return obsidian.Note
M.daily = function(opts)
  opts = opts or {}
  local timestamp

  if opts.offset then
    assert(type(opts.offset) == "number", "offset must be a number")
    timestamp = os.time() + (opts.offset * 3600 * 24)
  else
    timestamp = opts.date or os.time()
  end

  return _daily(timestamp, opts)
end

---@param offset_start integer
---@param offset_end integer
---@param callback fun(note: obsidian.Note)
M.pick = function(offset_start, offset_end, callback)
  resolvers.resolve("date", {
    intent = "open_daily",
    cadence = "daily",
    offset_start = offset_start,
    offset_end = offset_end,
  }, function(result)
    if not result or not result.timestamp then
      return
    end
    callback(M.daily { date = result.timestamp })
  end)
end

return M
