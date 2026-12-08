local moment = require "obsidian.lib.moment"
local Note = require "obsidian.note"
local Path = require "obsidian.path"
local api = require "obsidian.api"
local Workspace = require "obsidian.workspace"

local M = {}

--- Token patterns ordered from smallest to largest time unit.
--- The first match determines the increment unit.
---@type {pattern: string, field: string}[]
local TOKEN_UNITS = {
  -- Seconds (smallest unit)
  { pattern = "ss", field = "sec" },
  { pattern = "s", field = "sec" },
  -- Minutes
  { pattern = "mm", field = "min" },
  { pattern = "m", field = "min" },
  -- Hours
  { pattern = "HH", field = "hour" },
  { pattern = "hh", field = "hour" },
  { pattern = "H", field = "hour" },
  { pattern = "h", field = "hour" },
  -- Days
  { pattern = "DDDD", field = "day" },
  { pattern = "DDD", field = "day" },
  { pattern = "DD", field = "day" },
  { pattern = "Do", field = "day" },
  { pattern = "D", field = "day" },
  -- Months
  { pattern = "MMMM", field = "month" },
  { pattern = "MMM", field = "month" },
  { pattern = "MM", field = "month" },
  { pattern = "M", field = "month" },
  -- Years (largest unit)
  { pattern = "YYYY", field = "year" },
  { pattern = "GGGG", field = "year" },
  { pattern = "YY", field = "year" },
  { pattern = "GG", field = "year" },
}

--- Get the smallest time unit present in a moment.js format string.
---@param fmt string The format string (e.g., "YYYYMMDDHHmm")
---@return string field The date field to increment ("sec", "min", "hour", "day", "month", "year")
local function get_smallest_unit(fmt)
  for _, token in ipairs(TOKEN_UNITS) do
    if fmt:find(token.pattern) then
      return token.field
    end
  end
  return "day" -- fallback
end

--- Increment a timestamp by the smallest unit present in the format.
---@param timestamp integer Unix timestamp
---@param fmt string The format string
---@return integer new_timestamp
local function increment_timestamp(timestamp, fmt)
  local unit = get_smallest_unit(fmt)
  local date = os.date("*t", timestamp)
  date[unit] = date[unit] + 1
  return os.time(date)
end

-- Generate unique ID with collision handling (increments timestamp by smallest unit)
---
---@param timestamp integer|nil Unix timestamp (defaults to os.time())
---@param fmt string The format string (e.g., "YYYYMMDDHHmm")
---@param existing_stems table<string, boolean> Map of existing file stems
---@return string id The unique note ID
---@return integer timestamp The final timestamp used
local function generate_unique_id(timestamp, fmt, existing_stems)
  timestamp = timestamp or os.time()
  local date_id = moment.format(timestamp, fmt)

  while existing_stems[date_id] do
    timestamp = increment_timestamp(timestamp, fmt)
    date_id = moment.format(timestamp, fmt)
  end

  return date_id, timestamp
end

---Resolve the directory where a unique note will be created.
---@param dir string|obsidian.Path|?
---@param source_path string|obsidian.Path|?
---@return obsidian.Path
local function resolve_unique_note_dir(dir, source_path)
  if dir then
    local path = Path.new(dir)
    return path:is_absolute() and path:resolve()
      or Path.new(vim.fs.joinpath(Workspace.dir(source_path), tostring(path)))
  end

  local unique_note_folder = Obsidian.opts.unique_note.folder
  local root = Workspace.dir(source_path)
  return Path.new(unique_note_folder and vim.fs.joinpath(root, unique_note_folder) or root)
end

---@param timestamp integer?
---@param dir string|obsidian.Path|? Directory in which to check for an existing unique note ID.
---@param opts { create_dir: boolean|? }|?
---@return string? A unique note ID based on the timestamp and format, ensuring no collisions with existing
function M.new_unique_id(timestamp, dir, opts)
  timestamp = timestamp or os.time()

  local folder_path = resolve_unique_note_dir(dir)

  if folder_path:is_dir() == false then
    local create = opts and opts.create_dir
    if not create then
      create = api.confirm("Unique note folder does not exist: \n" .. tostring(folder_path) .. "\nCreate it now?")
        == "Yes"
    end
    if create then
      folder_path:mkdir { parents = true }
    else
      return
    end
  end

  local format = Obsidian.opts.unique_note.format

  if type(format) == "function" then
    return format() -- skip the default generation logic if user provides a custom function
  end
  ---@cast format string

  -- Collect existing file stems to check for collisions
  local existing_stems = {}
  for file, t in vim.fs.dir(tostring(folder_path)) do
    if t == "file" then
      local stem = file:gsub("%.%w+$", "")
      existing_stems[stem] = true
    end
  end

  local date_id = generate_unique_id(timestamp, format, existing_stems)

  return date_id
end

---@class obsidian.unique.NoteOpts: obsidian.note.NoteOpts
---@field write? boolean Persist the note immediately. Defaults to true.
---@field create_dir? boolean Create a missing unique folder without prompting. Defaults to false.

---@param timestamp integer?
---@param opts obsidian.unique.NoteOpts?
---@return obsidian.Note? A new unique note instance with a unique ID based on the timestamp and format.
function M.new_unique_note(timestamp, opts)
  opts = opts or {}
  local dir = resolve_unique_note_dir(opts.dir, opts.source_path)
  local unique_id = M.new_unique_id(timestamp, dir, { create_dir = opts.create_dir })
  if not unique_id then
    return
  end

  local default = {
    id = unique_id,
    template = Obsidian.opts.unique_note.template,
    dir = dir,
    verbatim = true,
    scope = "unique",
  }

  opts = vim.tbl_extend("force", default, opts)

  local note = Note.create(opts)
  if opts.write ~= false then
    note = note:write()
  end
  return note
end

---@param timestamp integer?
---@return string? A wiki link to the unique note (e.g., "[[20240615]]")
function M.new_unique_link(timestamp)
  local unique_id = M.new_unique_id(timestamp)
  -- NOTE: only do wiki link because obsidian app only do wiki link regardless of link style, and there's no valid alias for unique note
  if not unique_id then
    return
  end
  return "[[" .. unique_id .. "]]"
end

return M
