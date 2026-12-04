local M = {}
local yaml = require "obsidian.yaml"
local validator = require "obsidian.frontmatter.validator"

---@param list string[]
local function sort_by_list(list)
  return function(a, b)
    local a_idx, b_idx = nil, nil
    for i, k in ipairs(list) do
      if a == k then
        a_idx = i
      end
      if b == k then
        b_idx = i
      end
    end
    if a_idx ~= nil and b_idx ~= nil then
      return a_idx < b_idx
    elseif a_idx ~= nil then
      return true
    elseif b_idx ~= nil then
      return false
    else
      return a < b
    end
  end
end

--- Get frontmatter lines to be written
---
---@param t table<string, any>
---@param order? string[] | fun(a: any, b: any): boolean
---
---@return string[]
M.dump = function(t, order)
  local lines = { "---" }
  local order_f

  if order and type(order) == "table" and not vim.tbl_isempty(order) then
    order_f = sort_by_list(order)
  elseif order and type(order) == "function" then
    order_f = order
  end

  for _, line in ipairs(yaml.dumps_lines(t, order_f)) do
    table.insert(lines, line)
  end

  table.insert(lines, "---")

  return lines
end

local function decode(lines, opts)
  local ok, data, _, elements, fields = pcall(yaml.loads, lines, opts)
  if not ok then
    return { data = {}, elements = {}, fields = {} }
  end
  return { data = type(data) == "table" and data or {}, elements = elements, fields = fields }
end

---@param path string|obsidian.Path?
---@return { id: string|?, tags: string[]|?, aliases: string[]|? }
---@return table<string, any> metadata
---@return string[] errors
---@return obsidian.yaml.Element[] elements Raw scalar occurrences before validation/normalization.
local function validate(parsed, path)
  local data, elements = parsed.data, parsed.elements
  local metadata, ret, errors = {}, {}, {}
  for k, v in pairs(data) do
    if validator[k] ~= nil then
      local value, err = validator[k](v, tostring(path))
      if err ~= nil then
        errors[#errors + 1] = err
      else
        ret[k] = value
      end
    else
      metadata[k] = v
    end
  end

  return ret, metadata, errors, elements
end

--- Parse and validate the YAML body, without the boundary lines.
---@param lines string[]
---@param path string|obsidian.Path?
---@param opts obsidian.yaml.ParseOpts?
M.parse = function(lines, path, opts)
  return validate(decode(lines, opts), path)
end

-- Buffer notes and property queries share a parse, not mutable note metadata.
local snapshots = setmetatable({}, { __mode = "k" })

---@param document obsidian.parse.Document
---@param shared boolean
local function snapshot(document, shared)
  if shared and snapshots[document] then
    return snapshots[document]
  end
  local body = document.frontmatter and document.frontmatter.body_range
  if not body or body.start_row == body.end_row then
    return { data = {}, elements = {}, fields = {} }
  end
  local lines = vim.list_slice(document.lines, body.start_row + 1, body.end_row)
  local parsed = decode(lines, { base_row = body.start_row, collect_fields = shared })
  if shared then
    snapshots[document] = parsed
  end
  return parsed
end

--- Disk scans do not need field positions or a second copy of the decoded YAML.
---@param document obsidian.parse.Document
---@param path string|obsidian.Path?
---@param shared boolean Whether this is a shared buffer snapshot.
M.from_document = function(document, path, shared)
  local parsed = snapshot(document, shared)
  if shared then
    parsed = { data = vim.deepcopy(parsed.data), elements = vim.deepcopy(parsed.elements) }
  end
  return validate(parsed, path)
end

---@param document obsidian.parse.Document
---@return obsidian.yaml.Field[] fields Read-only, in source order.
M.fields = function(document)
  return document:replaceable_frontmatter_range() and snapshot(document, true).fields or {}
end

return M
