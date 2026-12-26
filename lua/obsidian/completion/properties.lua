local BufferDocument = require "obsidian.document"
local Pos = require "obsidian.pos"
local Range = require "obsidian.range"
local yaml = require "obsidian.yaml"
local yaml_util = require "obsidian.yaml.util"

local M = {}

---@class obsidian.completion.PropertyTarget
---@field range obsidian.Range
---@field key? string Present for value completion only.
---@field used table<any, boolean>
---@field prefix? string
---@field suffix? string
---@field flow? boolean

---@param target obsidian.completion.PropertyTarget
---@param value obsidian.properties.Scalar
---@return string
function M.insert_text(target, value)
  local text = tostring(value)
  if target.key then
    if target.flow and type(value) == "string" and value:find "[,%[%]{}]" then
      text = yaml.quote_string(value)
    else
      text = yaml.dumps(value)
    end
  end
  return (target.prefix or "") .. text .. (target.suffix or "")
end

-- Only offer names we can safely insert unquoted at column zero.
function M.plain_key(text)
  return text:match "^[%w_()/\128-\255][%w_()/%. \128-\255%-]*$" ~= nil
end

local function mapping_key(line)
  if line:find "^%s" then
    return nil
  end
  local separator = line:find ":%s" or line:find ":$"
  if separator then
    return vim.trim(line:sub(1, separator - 1))
  end
end

-- Isolate the current property so unrelated, unfinished YAML doesn't disable completion.
local function continuation(line)
  return line and (line == "" or line:find "^[%s#]" or line:find "^%-%s" or line == "-")
end

---@param lines string[]
---@param body obsidian.Range
---@param cursor obsidian.Pos
---@return obsidian.completion.PropertyTarget?
local function value_target(lines, body, cursor)
  local first, last = cursor.row, cursor.row
  while first > body.start_row and continuation(lines[first + 1]) do
    first = first - 1
  end
  local key = mapping_key(lines[first + 1] or "")
  if not key or not M.plain_key(key) or key == "id" then
    return
  end
  while last + 1 < body.end_row and continuation(lines[last + 2]) do
    last = last + 1
  end

  local block = vim.list_slice(lines, first + 1, last + 1)
  local index = cursor.row - first + 1
  local line = assert(block[index], "missing property line")
  local before, after = line:sub(1, cursor.col), line:sub(cursor.col + 1)
  local flow = first == cursor.row and line:find "^[^:]+:%s+%[" ~= nil
  -- Let the parser see a complete inline list and a scalar for an empty slot.
  -- Neither the placeholder nor the closing bracket belongs in the edit.
  if flow and not line:find "]" then
    after = after .. "]"
  end
  local slot = flow and before:find "[%[,]%s*$" and after:find "^%s*[,%]]"
  block[index] = before .. (slot and "x" or "") .. after

  local ok, _, _, elements = pcall(yaml.loads, block, { base_row = first })
  if not ok then
    return
  end
  local current, used = nil, {}
  for _, element in ipairs(elements) do
    local path, range = element.path, element.range
    if path[1] ~= key or #path > 2 or ((flow or #path == 2) and type(path[2]) ~= "number") then
      return
    end
    if
      range.start_row == cursor.row
      and range.end_row == cursor.row
      and cursor.col >= range.start_col
      and (cursor.col <= range.end_col or (Range.is_empty(range) and before:sub(range.end_col + 1):match "^%s*$"))
    then
      current = element
    else
      used[element.value] = true
    end
  end
  if not current then
    return
  end
  local range = current.range
  if slot and (range.start_col ~= cursor.col or range.end_col ~= cursor.col + 1) then
    return
  end
  local prefix, suffix = "", ""
  if slot or Range.is_empty(range) then
    range = Range.from_positions(cursor, cursor)
    prefix = before:find "[:%-]$" and " " or ""
    suffix = after:find "^#" and " " or ""
  else
    local raw = line:sub(range.start_col + 1, range.end_col)
    if raw:find "^[!&*{}%[%]#|>]" or raw:find "%s#" then
      return
    end
  end

  -- Give the formatter a sequence for these list properties, never a nested list.
  if #current.path == 1 and (key == "tags" or key == "aliases") then
    flow = true
    prefix, suffix = prefix .. "[ ", " ]" .. suffix
  end
  return { key = key, range = range, used = used, flow = flow, prefix = prefix, suffix = suffix }
end

---@param request obsidian.completion.Request
---@return obsidian.completion.PropertyTarget?
function M.target(request)
  local document = BufferDocument.get(request.bufnr)
  local body = document.frontmatter and document.frontmatter.body_range
  local cursor = Pos.new(request.line, request.character)
  if not body or not Range.contains_pos(body, cursor) then
    return
  end

  local line = document.lines[cursor.row + 1] or ""
  local existing = mapping_key(line)
  local key = existing or line
  if cursor.col > #key or (key ~= "" and not M.plain_key(key)) then
    if existing or line:find "^%s*%-%s" or line:find "^%s*%-$" then
      return value_target(document.lines, body, cursor)
    end
    return
  end

  local used = {}
  for row = body.start_row, body.end_row - 1 do
    if row ~= cursor.row then
      local sibling = mapping_key(document.lines[row + 1] or "")
      if sibling then
        used[yaml_util.strip_enclosing_chars(sibling)] = true
      end
    end
  end
  return {
    range = Range.new(cursor.row, 0, cursor.row, #key),
    used = used,
    suffix = existing and "" or ": ",
  }
end

return M
