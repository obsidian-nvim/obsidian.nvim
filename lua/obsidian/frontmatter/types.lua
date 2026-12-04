--- Vault-wide property declarations, independent of note serialization.
local Document = require "obsidian.document"
local Frontmatter = require "obsidian.frontmatter"
local Pos = require "obsidian.pos"
local Range = require "obsidian.range"
local Workspace = require "obsidian.workspace"
local filetypes = require "obsidian.filetypes"
local fs = require "obsidian.fs"

local M = {}
M.choices = { "text", "multitext", "number", "checkbox", "date", "datetime" }
local builtins = { aliases = "aliases", tags = "tags", cssclasses = "multitext" }

local function load_config(dir)
  local file = vim.fs.joinpath(tostring(dir), ".obsidian", "types.json")
  local contents, err = fs.read_file(file)
  if not contents then
    local _, _, code = vim.uv.fs_stat(file)
    if code == "ENOENT" then
      return { types = vim.empty_dict() }, file
    end
    return nil, err
  end
  local ok, config = pcall(vim.json.decode, contents)
  if not ok or type(config) ~= "table" or vim.islist(config) then
    return nil, "Invalid JSON object: " .. file
  end
  if config.types == nil then
    config.types = vim.empty_dict()
  elseif type(config.types) ~= "table" or vim.islist(config.types) then
    return nil, "Invalid property types: " .. file
  end
  return config, file
end

--- Ignore unreadable declarations for lookups, but never overwrite them on assignment.
local function declarations(dir)
  local config = load_config(dir)
  local registry = {}
  for key, kind in pairs(config and config.types or {}) do
    if type(kind) == "string" then
      registry[vim.fn.tolower(key)] = kind
    end
  end
  return registry
end

---@param dir string|obsidian.Path
---@param key string
---@param kind string
function M.set(dir, key, kind)
  key = vim.fn.tolower(key)
  assert(not builtins[key] and vim.list_contains(M.choices, kind), "Not an assignable property type")
  local config, file = load_config(dir)
  assert(config, file)
  for name in pairs(config.types) do
    if vim.fn.tolower(name) == key then
      config.types[name] = nil
    end
  end
  config.types[key] = kind
  vim.fn.mkdir(vim.fs.dirname(file), "p")
  fs.atomic_write(file, vim.json.encode(config) .. "\n")
end

--- Only a note's owning workspace can supply its schema. Never fall back to
--- the selected workspace for an unnamed buffer, template or unrelated file.
---@param buf integer
---@param row? integer
---@return obsidian.yaml.Field[], obsidian.Workspace?
local function fields(buf, row)
  local doc = Document.get(buf)
  local body = doc.frontmatter and doc.frontmatter.body_range
  if not body or (row and (row < body.start_row or row >= body.end_row)) then
    return {}
  end
  local path = vim.api.nvim_buf_get_name(buf)
  local ws = Workspace.find(path)
  if not ws or not filetypes.is_note(path, ws) then
    return {}
  end
  return Frontmatter.fields(doc), ws
end

---@param buf integer
---@param row integer
---@return obsidian.yaml.Field?, obsidian.Workspace?
local function field_at(buf, row)
  local entries, ws = fields(buf, row)
  for _, field in ipairs(entries) do
    if field.row == row then
      return field, ws
    end
  end
end

--- Type assignment needs the header, not the current contents of types.json.
---@param buf integer
---@param row integer
---@return string? key
function M.assignable_key(buf, row)
  local field = field_at(buf, row)
  if field and not builtins[vim.fn.tolower(field.key)] then
    return field.key
  end
end

---@class obsidian.frontmatter.Property : obsidian.yaml.Field
---@field type string?
---@field explicit boolean

---@return obsidian.frontmatter.Property
local function property(field, registry)
  local key = vim.fn.tolower(field.key)
  local result = vim.deepcopy(field)
  result.type = registry[key] or builtins[key]
  result.explicit = registry[key] ~= nil
  return result
end

--- Navigation and editing both target the literal value inside any YAML quotes.
--- Never treat a decoded escape, collection or multiline value as a byte range.
---@param buf integer
---@param row integer
---@return obsidian.frontmatter.Property?, obsidian.Workspace?
function M.scalar_at(buf, row)
  local field, ws = field_at(buf, row)
  if not field or not field.scalar or not ws then
    return
  end
  local result = property(field, declarations(ws.root))
  local range = result.scalar
  if range and type(field.value) == "string" then
    local line = Document.get(buf).lines[row + 1] or ""
    if line:sub(range.start_col + 1, range.end_col):match [[^(["']).*%1$]] then
      range.start_col, range.end_col = range.start_col + 1, range.end_col - 1
    end
    if line:sub(range.start_col + 1, range.end_col) ~= field.value then
      return
    end
  end
  return result, ws
end

--- Read the top-level properties in source order without coercing YAML values.
---@param buf integer
---@param range? obsidian.Range Limit results to headers whose separator is in this range.
---@return obsidian.frontmatter.Property[]
function M.list(buf, range)
  local entries, ws = fields(buf)
  if not ws then
    return {}
  end
  local result, registry = {}, nil
  for _, field in ipairs(entries) do
    if not range or Range.contains_pos(range, Pos.new(field.row, field.colon)) then
      -- Body-only inlay requests should not open the schema file.
      registry = registry or declarations(ws.root)
      result[#result + 1] = property(field, registry)
    end
  end
  return result
end

return M
