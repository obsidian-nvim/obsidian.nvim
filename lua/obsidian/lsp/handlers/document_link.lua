local vim_uri = require("obsidian.compat").uri
local Range = require "obsidian.range"
local fs = require "obsidian.fs"
local link = require "obsidian.link"
local parse_refs = require "obsidian.parse.refs"

---@param params lsp.DocumentLinkParams
---@param handler fun(_: any, res: lsp.DocumentLink[])
return function(params, handler)
  local fname = vim_uri.to_fname(params.textDocument.uri)
  local bufnr = vim_uri.to_buf(params.textDocument.uri)

  local lines
  if bufnr ~= 0 and vim.api.nvim_buf_is_loaded(bufnr) then
    lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  else
    lines = fs.read_lines(fname)
    if not lines then
      return handler(nil, {})
    end
  end

  ---@type lsp.DocumentLink[]
  local res = {}
  for i, line in ipairs(lines) do
    for _, ref in ipairs(parse_refs.extract(line, { row = i - 1 })) do
      -- Footnotes reference in-file definitions, not documents.
      if ref.kind ~= "footnote" then
        local location = ref.target
        local decoded = vim_uri.decode(location)
        if decoded then
          ---@cast decoded string
          location = decoded
        end
        local path = link.resolve_link_path(location, fname)
        if path then
          res[#res + 1] = {
            range = Range.to_lsp(ref.range, "utf-8"),
            target = vim_uri.from_fname(path),
          }
        end
      end
    end
  end

  handler(nil, res)
end
