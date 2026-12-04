--- Vault-wide property declarations, independent of note serialization.
local M = {}
M.choices = { "text", "multitext", "number", "checkbox", "date", "datetime" }
M.builtins = { aliases = "aliases", tags = "tags", cssclasses = "multitext" }

function M.vault(buf)
  local api = require "obsidian.api"
  local path = vim.api.nvim_buf_get_name(buf)
  local ws = api.find_workspace(path)
  if ws and api.path_is_note(path, ws) then
    return tostring(api.resolve_workspace_dir(path))
  end
end

local function load_config(dir)
  local file = vim.fs.joinpath(dir, ".obsidian", "types.json")
  local f, err, code = io.open(file, "r")
  if not f then
    if code == 2 then
      return { types = vim.empty_dict() }, file
    end
    return nil, err
  end
  local contents = f:read "*a"
  f:close()
  local ok, config = pcall(vim.json.decode, contents)
  if not ok or type(config) ~= "table" or vim.islist(config) then
    return nil, "Invalid JSON object: " .. file
  end
  if config.types == nil then
    config.types = vim.empty_dict()
  end
  if type(config.types) ~= "table" or vim.islist(config.types) then
    return nil, "Invalid property types: " .. file
  end
  return config, file
end

function M.read(dir)
  local config = load_config(dir)
  local registry = {}
  for key, kind in pairs(config and config.types or {}) do
    if type(kind) == "string" then
      registry[vim.fn.tolower(key)] = kind
    end
  end
  return registry
end

function M.set(dir, key, kind)
  key = vim.fn.tolower(key)
  assert(not M.builtins[key] and vim.list_contains(M.choices, kind), "Not an assignable property type")
  local config, file = load_config(dir)
  assert(config, file)
  for name in pairs(config.types) do
    if vim.fn.tolower(name) == key then
      config.types[name] = nil
    end
  end
  config.types[key] = kind
  local json = vim.json.encode(config)
  vim.fn.mkdir(vim.fs.dirname(file), "p")
  local fd, tmp = vim.uv.fs_mkstemp(file .. ".XXXXXX")
  assert(fd, tmp)
  local bytes, err = vim.uv.fs_write(fd, json .. "\n", 0)
  local closed, close_err = vim.uv.fs_close(fd)
  if bytes ~= #json + 1 or not closed then
    vim.uv.fs_unlink(tmp)
    error(err or close_err or "Incomplete types.json write")
  end
  local renamed, rename_err = vim.uv.fs_rename(tmp, file)
  if not renamed then
    vim.uv.fs_unlink(tmp)
    error(rename_err)
  end
end

local snapshots = setmetatable({}, { __mode = "k" })

--- Per-buffer YAML snapshot. Collections have a header even without scalar elements.
local function fields(buf, row)
  local doc = require("obsidian.document").get(buf)
  local fm = doc.frontmatter
  if not fm or not fm.body_range or fm.termination ~= "delimiter" then
    return {}
  end
  local first, last = fm.body_range.start_row, fm.body_range.end_row
  if row and (row < first or row >= last) then
    return {}
  end
  if not snapshots[doc] then
    local parser = require("obsidian.yaml.parser").new()
    local ok, values, _, elements =
      pcall(parser.parse, parser, vim.api.nvim_buf_get_lines(buf, first, last, false), { base_row = first })
    local result = {}
    if ok then
      result = parser.fields
      for _, field in pairs(result) do
        field.value = values[field.key]
      end
      for _, e in ipairs(elements) do
        local field = result[e.range.start_row]
        if field and #e.path == 1 and e.range.end_row == field.row then
          field.scalar = e.range
        end
      end
    end
    snapshots[doc] = result
  end
  return snapshots[doc]
end

function M.at(buf, row)
  local field = fields(buf, row)[row]
  if not field then
    return
  end
  local dir = M.vault(buf)
  if not dir then
    return
  end
  local key = vim.fn.tolower(field.key)
  local registry = M.read(dir)
  local explicit = registry[key]
  return field, dir, explicit or M.builtins[key]
end

--- Read the top-level properties in document order, including collections, nulls,
--- and false. Declarations describe the vault schema; they never coerce YAML.
function M.list(buf)
  local dir = M.vault(buf)
  if not dir then
    return {}
  end
  local registry, result = M.read(dir), {}
  for _, field in pairs(fields(buf)) do
    local key = vim.fn.tolower(field.key)
    result[#result + 1] = {
      key = field.key,
      row = field.row,
      value = vim.deepcopy(field.value),
      type = registry[key] or M.builtins[key],
      explicit = registry[key] ~= nil,
    }
  end
  table.sort(result, function(a, b)
    return a.row < b.row
  end)
  return result
end

function M.hints(buf, range)
  local result, registry = {}, nil
  for row, field in pairs(fields(buf)) do
    local col = field.colon
    if
      not range
      or (
        (row > range.start.line or row == range.start.line and col >= range.start.character)
        and (row < range["end"].line or row == range["end"].line and col < range["end"].character)
      )
    then
      if not registry then
        local dir = M.vault(buf)
        if not dir then
          break
        end
        registry = M.read(dir)
      end
      local kind = registry[vim.fn.tolower(field.key)]
      if type(kind) == "string" then
        result[#result + 1] =
          { position = { line = row, character = col }, label = "(" .. kind .. ")", paddingLeft = true, kind = 1 }
      end
    end
  end
  return result
end

return M
