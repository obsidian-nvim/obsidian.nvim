local vim_uri = require("obsidian.compat").uri
local Workspace = require "obsidian.workspace"

---@param params lsp.DidSaveTextDocumentParams
---@param dispatchers vim.lsp.rpc.Dispatchers?
return function(params, dispatchers)
  local uri = params and params.textDocument and params.textDocument.uri
  if not uri then
    return
  end

  local ok, path = pcall(vim_uri.to_fname, uri)
  if ok then
    local workspace = Workspace.find(path)
    if workspace and Workspace.options(workspace).file.watch == false then
      -- No filesystem event will follow. The metadata cache also consumes this event.
      require("obsidian.lsp.watchfiles").handle { { uri = uri, type = vim.lsp.protocol.FileChangeType.Changed } }
    else
      require("obsidian.cache").notes.refresh(path)
      require("obsidian.search.unresolved_index").did_save(path)
    end
  end
  require("obsidian.lsp.inlay_hint_cache").invalidate(vim_uri.to_buf(uri))

  if dispatchers then
    dispatchers.server_request "workspace/inlayHint/refresh"
  end
end
