local M = {}

--- Remove duplicate list values in place, preserving their first occurrence.
---@deprecated use `vim.list.unique()` instead.
---@generic T
---@param values T[]
---@param key? fun(value: T): any
---@return T[]
M.list_unique = function(values, key)
  return vim.list.unique(values, key)
end

--- Neovim 0.13 moved the URI functions into vim.uri.
--- Remove on 0.14 release.
---@class obsidian.compat.Uri
---@field decode fun(str: string): string
---@field encode fun(str: string, rfc?: "rfc2396"|"rfc2732"|"rfc3986"): string
---@field from_buf fun(buf: integer): string
---@field from_fname fun(path: string): string
---@field to_buf fun(uri: string): integer
---@field to_fname fun(uri: string): string
---@type obsidian.compat.Uri
M.uri = vim.fn.has "nvim-0.13" == 1 and vim.uri
  or {
    decode = vim.uri_decode,
    encode = vim.uri_encode,
    from_buf = vim.uri_from_bufnr,
    from_fname = vim.uri_from_fname,
    to_buf = vim.uri_to_bufnr,
    to_fname = vim.uri_to_fname,
  }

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
