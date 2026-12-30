local volatile = require "obsidian.cache.volatile"

local M = {}
local values = volatile.buffer_values { max_entries_per_buffer = 16 }

---@param uri string?
---@param range lsp.Range|?
---@return string
local function response_key(uri, range)
  return (uri or "buffer") .. ":" .. vim.inspect(range)
end

---@return string
local function epoch()
  local current = require("obsidian.workspace").current(true)
  local root = current and tostring(current.root) or ""
  return root .. ":" .. tostring(require("obsidian.cache").generation())
end

---@param bufnr integer
---@param allow_stale? boolean
---@return table
local function revision(bufnr, allow_stale)
  if allow_stale then
    return {}
  end
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return { valid = false }
  end
  local name = vim.api.nvim_buf_get_name(bufnr)
  local ws = require("obsidian.workspace").find(name)
  return {
    changedtick = vim.api.nvim_buf_get_changedtick(bufnr),
    name = name,
    aliases = ws and require("obsidian._source").aliases(tostring(ws.root)),
  }
end

---@param uri string?
---@param bufnr integer
---@param range lsp.Range|?
---@param opts { allow_stale: boolean? }|?
---@return lsp.InlayHint[]?
function M.get(uri, bufnr, range, opts)
  return values:get(bufnr, response_key(uri, range), {
    epoch = epoch(),
    revision = revision(bufnr, opts and opts.allow_stale),
  }, opts)
end

---@param uri string?
---@param bufnr integer
---@param range lsp.Range|?
---@param hints lsp.InlayHint[]
function M.set(uri, bufnr, range, hints)
  values:set(bufnr, response_key(uri, range), {
    epoch = epoch(),
    revision = revision(bufnr),
  }, vim.deepcopy(hints))
end

---@param bufnr integer|?
function M.invalidate(bufnr)
  values:invalidate(bufnr)
end

return M
