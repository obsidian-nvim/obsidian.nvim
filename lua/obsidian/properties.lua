--- Vault frontmatter queries shared by scripts, the picker and completion.
local filetypes = require "obsidian.filetypes"
local fs = require "obsidian.util.fs"
local Workspace = require "obsidian.workspace"

local M = {}

---@alias obsidian.properties.Scalar string|number|boolean

---@class obsidian.properties.Note
---@field path string
---@field display_name string

---@class obsidian.properties.Key
---@field name string
---@field count integer Number of notes carrying this key.

---@class obsidian.properties.Value
---@field value obsidian.properties.Scalar
---@field count integer Number of notes containing this scalar or list item.

---@alias obsidian.properties.Filter obsidian.properties.Scalar|fun(value: obsidian.properties.Scalar): boolean

---@class obsidian.properties.Catalog
---@field keys fun(): obsidian.properties.Key[]
---@field values fun(key: string): obsidian.properties.Value[]
---@field notes fun(key: string, filter?: obsidian.properties.Filter): obsidian.properties.Note[]

---@class obsidian.properties.LoadOpts
---@field source_path? string|obsidian.Path Use the vault owning this path instead of the selected workspace.
---@field refresh? boolean Rebuild the catalog even if no file change was reported.

---@class obsidian.properties.Column
---@field notes obsidian.properties.Note[]
---@field values table<obsidian.properties.Scalar, obsidian.properties.Note[]>

---@param column obsidian.properties.Column
---@param note obsidian.properties.Note
---@param value any
local function add_value(column, note, value)
  if value == nil or value == vim.NIL or type(value) == "table" then
    return
  end
  local matches = column.values[value]
  if not matches then
    matches = {}
    column.values[value] = matches
  end
  -- All items of a note are added together. Count repeated list items once.
  if matches[#matches] ~= note then
    matches[#matches + 1] = note
  end
end

---@param columns table<string, obsidian.properties.Column>
---@param note obsidian.properties.Note
---@param properties table<string, any>
local function add_note(columns, note, properties)
  for key, value in pairs(properties) do
    if type(key) == "string" then
      local column = columns[key]
      if not column then
        column = { notes = {}, values = {} }
        columns[key] = column
      end
      column.notes[#column.notes + 1] = note
      if vim.islist(value) then
        for _, item in ipairs(value) do
          add_value(column, note, item)
        end
      else
        add_value(column, note, value)
      end
    end
  end
end

--- Return fresh results so a script can sort or modify them without changing the index.
---@param columns table<string, obsidian.properties.Column>
---@return obsidian.properties.Catalog
local function catalog(columns)
  return {
    keys = function()
      local keys = {}
      for name, column in pairs(columns) do
        keys[#keys + 1] = { name = name, count = #column.notes }
      end
      table.sort(keys, function(a, b)
        return a.name < b.name
      end)
      return keys
    end,
    values = function(key)
      local values = {}
      local column = columns[key]
      for value, notes in pairs(column and column.values or {}) do
        values[#values + 1] = { value = value, count = #notes }
      end
      table.sort(values, function(a, b)
        local left, right = tostring(a.value), tostring(b.value)
        if left == right then
          return type(a.value) < type(b.value)
        end
        return left < right
      end)
      return values
    end,
    notes = function(key, filter)
      local column = columns[key]
      if not column then
        return {}
      end
      local by_path = {}
      local function collect(matches)
        for _, note in ipairs(matches or {}) do
          by_path[note.path] = { path = note.path, display_name = note.display_name }
        end
      end
      if type(filter) == "function" then
        for value, matches in pairs(column.values) do
          if filter(value) then
            collect(matches)
          end
        end
      else
        collect(filter == nil and column.notes or column.values[filter])
      end
      local notes = vim.tbl_values(by_path)
      table.sort(notes, function(a, b)
        return a.path < b.path
      end)
      return notes
    end,
  }
end

-- Keep paths, labels and scalar lookups, not the parsed notes or their contents.
local function build(dir, done)
  local cache = require "obsidian.cache"
  local columns = {}
  if cache.is_enabled(dir) then
    cache.when_ready(function()
      for path, row in pairs(cache.notes.all()) do
        if row.properties then
          local name = (row.aliases and row.aliases[#row.aliases]) or row.id or cache.notes.basename(path)
          add_note(columns, { path = path, display_name = name }, row.properties)
        end
      end
      done(columns)
    end)
    return
  end

  local cache_note = require "obsidian.cache.note"
  require("obsidian.search").find_notes_async("", function(notes)
    for _, note in ipairs(notes) do
      add_note(columns, { path = tostring(note.path), display_name = note:display_name() }, cache_note.properties(note))
    end
    done(columns)
  end, { dir = dir })
end

local index = require("obsidian.cache.volatile").vault_index {
  build = build,
  version = function(dir)
    local cache = require "obsidian.cache"
    return cache.is_enabled(dir) and cache.generation()
  end,
  matches = function(root, events)
    local function touches(path)
      return path and filetypes.kind(path) == "note" and fs.is_subpath(path, root)
    end
    for _, event in ipairs(events) do
      if touches(event.path) or touches(event.old_path) or touches(event.new_path) then
        return true
      end
    end
    return false
  end,
}

--- Query one snapshot of the vault's saved frontmatter. Concurrent requests share
--- a build. The callback may run immediately if the catalog is already available.
---@param callback fun(properties: obsidian.properties.Catalog)
---@param opts? obsidian.properties.LoadOpts
function M.load(callback, opts)
  local dir = Workspace.dir(opts and opts.source_path)
  if opts and opts.refresh then
    index:invalidate(dir)
  end
  index:get(dir, dir, function(columns)
    callback(catalog(columns or {}))
  end)
end

return M
