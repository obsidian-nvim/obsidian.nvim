local Range = require "obsidian.range"
local link = require "obsidian.link"
local link_resolver = require "obsidian.link._resolver"
local parse_refs = require "obsidian.parse.refs"

local MAX_ACTIVE_TARGETS = 4

---@param params lsp.DocumentLinkParams
---@param handler fun(err: lsp.ResponseError?, res: lsp.DocumentLink[]?)
return function(params, handler)
  local fname = vim.uri_to_fname(params.textDocument.uri)
  local bufnr = vim.uri_to_bufnr(params.textDocument.uri)

  local lines
  if bufnr ~= 0 and vim.api.nvim_buf_is_loaded(bufnr) then
    lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  else
    local f = io.open(fname, "r")
    if not f then
      return handler(nil, {})
    end
    lines = {}
    for line in f:lines() do
      lines[#lines + 1] = line
    end
    f:close()
  end

  ---@type { range: obsidian.Range, target: string }[]
  local refs = {}
  ---@type string[]
  local targets = {}
  ---@type table<string, string|false>
  local resolved = {}
  for i, line in ipairs(lines) do
    for _, ref in ipairs(parse_refs.extract(line, { row = i - 1 })) do
      -- Footnotes reference in-file definitions, not documents.
      if ref.kind ~= "footnote" then
        local target = link.parse(vim.uri_decode(ref.target))
        if target ~= "" then
          refs[#refs + 1] = { range = ref.range, target = target }
          if resolved[target] == nil then
            resolved[target] = false
            targets[#targets + 1] = target
          end
        end
      end
    end
  end

  if #targets == 0 then
    return handler(nil, {})
  end

  local resolve_path = link_resolver.new(fname)
  local next_index, remaining = 1, #targets
  local failed = false
  local function advance()
    local target = targets[next_index]
    if failed or not target then
      return
    end
    next_index = next_index + 1
    local ok, err = pcall(resolve_path, target, function(path)
      if failed then
        return
      end
      resolved[target] = path and vim.uri_from_fname(path) or false
      remaining = remaining - 1
      if remaining > 0 then
        advance()
        return
      end

      -- Keep document order, regardless of when each target finished.
      local res = {}
      for _, ref in ipairs(refs) do
        local target_uri = resolved[ref.target]
        if target_uri then
          res[#res + 1] = { range = Range.to_lsp(ref.range, "utf-8"), target = target_uri }
        end
      end
      handler(nil, res)
    end)
    if not ok then
      failed = true
      handler({ code = -32603, message = "internal error: " .. tostring(err) }, nil)
    end
  end

  for _ = 1, math.min(MAX_ACTIVE_TARGETS, #targets) do
    advance()
  end
end
