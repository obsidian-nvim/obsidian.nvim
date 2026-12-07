---@param params lsp.DidChangeWatchedFilesParams
---@param root string?
---@param refresh fun()|nil
return function(params, _, root, refresh)
  if not params or not params.changes then
    return
  end

  require("obsidian.lsp.watchfiles").handle(params.changes)
  if root and refresh and require("obsidian.diagnostics.workspace").enabled(root) then
    for _, change in ipairs(params.changes) do
      if
        vim.startswith(change.uri, "file:")
        and vim.endswith(change.uri, ".md")
        and require("obsidian.util.fs").is_subpath(vim.uri_to_fname(change.uri), root)
      then
        refresh()
        break
      end
    end
  end
end
