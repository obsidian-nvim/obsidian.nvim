--- Vault frontmatter vocabulary, independent of picker and completion UI.
local filetypes = require "obsidian.filetypes"
local fs = require "obsidian.util.fs"
local M = {}

---@class obsidian.properties.Note
---@field path string
---@field display_name string

---@class obsidian.properties.Record : obsidian.properties.Note
---@field properties table<string, any>

---@class obsidian.properties.Count
---@field name string
---@field count integer Number of notes carrying this key or value.

---@class obsidian.properties.Catalog
---@field keys fun(): obsidian.properties.Count[]
---@field values fun(key: string): obsidian.properties.Count[]
---@field notes fun(key: string, value: string): obsidian.properties.Note[]

---@param counts table<string, integer>
---@return obsidian.properties.Count[]
local function sorted_counts(counts)
  local entries = {}
  for name, count in pairs(counts) do
    entries[#entries + 1] = { name = name, count = count }
  end
  table.sort(entries, function(a, b)
    return a.name < b.name
  end)
  return entries
end

--- Values here are search labels, not serialized YAML. Don't expose Lua table addresses
--- for nested YAML, and count repeated list elements only once per note.
---@param value any
---@return table<string, boolean>
local function value_labels(value)
  local labels = {}
  local function add(item)
    if item ~= nil and item ~= vim.NIL and type(item) ~= "table" then
      labels[tostring(item)] = true
    end
  end
  if vim.islist(value) then
    for _, item in ipairs(value) do
      add(item)
    end
  else
    add(value)
  end
  return labels
end

---@param records obsidian.properties.Record[]
---@return obsidian.properties.Catalog
local function catalog(records)
  return {
    keys = function()
      local counts = {}
      for _, record in ipairs(records) do
        for key in pairs(record.properties) do
          counts[key] = (counts[key] or 0) + 1
        end
      end
      return sorted_counts(counts)
    end,
    values = function(key)
      local counts = {}
      for _, record in ipairs(records) do
        for label in pairs(value_labels(record.properties[key])) do
          counts[label] = (counts[label] or 0) + 1
        end
      end
      return sorted_counts(counts)
    end,
    notes = function(key, value)
      local matches = {}
      for _, record in ipairs(records) do
        if value_labels(record.properties[key])[value] then
          matches[#matches + 1] = { path = record.path, display_name = record.display_name }
        end
      end
      return matches
    end,
  }
end

--- Load once per interaction; all three queries see the same notes. Without a
--- metadata cache this searches the vault, so don't call it on every keystroke.
---@param callback fun(properties: obsidian.properties.Catalog)
---@param dir? obsidian.Path Workspace of the requesting buffer.
function M.load(callback, dir)
  dir = dir or require("obsidian.api").resolve_workspace_dir()
  local cache = require "obsidian.cache"
  ---@type obsidian.properties.Record[]
  local records = {}
  if cache.is_enabled() and tostring(dir) == tostring(Obsidian.dir) then
    cache.when_ready(function()
      for path, row in pairs(cache.notes.all()) do
        records[#records + 1] = {
          path = path,
          display_name = (row.id and tostring(row.id))
            or (row.aliases and row.aliases[#row.aliases])
            or cache.notes.basename(path),
          properties = row.properties or {},
        }
      end
      callback(catalog(records))
    end)
    return
  end

  require("obsidian.search").find_notes_async("", function(notes)
    for _, note in ipairs(notes) do
      local properties = vim.tbl_extend("force", {}, note.metadata or {})
      if #note.aliases == 0 then
        properties.aliases = nil
      end
      if #note.tags == 0 then
        properties.tags = nil
      end
      records[#records + 1] =
        { path = tostring(note.path), display_name = note:display_name(), properties = properties }
    end
    callback(catalog(records))
  end, { dir = dir })
end

-- Retain just the vocabulary, not all notes, between completion requests. The
-- index also coalesces requests arriving during the first uncached vault scan.
local fields = require("obsidian.cache.volatile").vault_index {
  version = function()
    return require("obsidian.cache").generation()
  end,
  matches = function(root, events)
    local function touches(path)
      return path and filetypes.is_note(path) and fs.is_subpath(path, root)
    end
    for _, event in ipairs(events) do
      if touches(event.path) or touches(event.old_path) or touches(event.new_path) then
        return true
      end
    end
    return false
  end,
  build = function(dir, done)
    M.load(function(properties)
      done(properties.keys())
    end, dir)
  end,
}

---@param dir obsidian.Path
---@param callback fun(keys: obsidian.properties.Count[])
function M.fields(dir, callback)
  fields:get(tostring(dir), dir, function(keys)
    callback(keys or {})
  end)
end

return M
