local M = {}

local has_nvim_0_12 = vim.fn.has "nvim-0.12" == 1

--- Remove duplicate list values in place, preserving their first occurrence.
--- Remove on 0.13 release
---@generic T
---@param values T[]
---@param key? fun(value: T): any
---@return T[]
M.list_unique = function(values, key)
  if has_nvim_0_12 then
    return vim.list.unique(values, key)
  end

  local seen = {}
  local write = 1
  local original_length = #values
  for read = 1, original_length do
    local value = values[read]
    local unique_key = value
    if key then
      unique_key = key(value)
    end
    if unique_key == nil or not seen[unique_key] then
      values[write] = value
      if unique_key ~= nil then
        seen[unique_key] = true
      end
      write = write + 1
    end
  end
  for i = write, original_length do
    values[i] = nil
  end
  return values
end

--- Encode scalar query parameters, keeping '%20' for spaces in Obsidian URIs.
--- Remove on 0.14 release
---@param params table<string, string|number>
---@return string
M.encode_query = function(params)
  if vim.uri and vim.uri.encode_query then
    return (vim.uri.encode_query(params):gsub("%+", "%%20"))
  end

  local function encode(value)
    local encoded = tostring(value):gsub("[^A-Za-z0-9*_.%-]", function(char)
      return ("%%%02X"):format(char:byte())
    end)
    return encoded
  end

  local keys = vim.tbl_keys(params)
  table.sort(keys)
  local items = {}
  for _, key in ipairs(keys) do
    items[#items + 1] = encode(key) .. "=" .. encode(params[key])
  end
  return table.concat(items, "&")
end

return M
