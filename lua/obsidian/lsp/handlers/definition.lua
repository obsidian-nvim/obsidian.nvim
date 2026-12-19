local vim_uri = require("obsidian.compat").uri
local api = require("obsidian").api

---@param params lsp.DefinitionParams
---@param handler fun(_:any, locations: lsp.Location[])
return function(params, handler)
  local bufnr = vim_uri.to_buf(params.textDocument.uri)
  local ref = api.cursor_ref(bufnr, params.position)
  if not ref then
    return handler(nil, {})
  end
  require("obsidian.lsp.handlers._definition").follow_link(ref, handler, bufnr)
end
