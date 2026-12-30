local vim_uri = require("obsidian.compat").uri

---@param params lsp.DidSaveTextDocumentParams
---@param dispatchers vim.lsp.rpc.Dispatchers?
return function(params, dispatchers)
  local uri = params and params.textDocument and params.textDocument.uri
  if not uri then
    return
  end

  local ok, path = pcall(vim_uri.to_fname, uri)
  if ok then
    require("obsidian.lsp.watchfiles").saved(path)
  end
  require("obsidian.lsp.inlay_hint_cache").invalidate(vim_uri.to_buf(uri))

  if dispatchers then
    dispatchers.server_request "workspace/inlayHint/refresh"
  end
end
