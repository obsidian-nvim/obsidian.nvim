local api = require "obsidian.api"
local filetypes = require "obsidian.filetypes"

---@param params lsp.DocumentDiagnosticParams
---@param reply fun(err: nil, result: lsp.FullDocumentDiagnosticReport)
return function(params, reply)
  local items = {}
  local uri = params.textDocument.uri
  if vim.startswith(uri, "file:") then
    local path = vim.uri_to_fname(uri)
    local buf = vim.fn.bufnr(path)
    if
      buf ~= -1
      and vim.api.nvim_buf_is_loaded(buf)
      and vim.api.nvim_buf_get_name(buf) == path
      and vim.b[buf].obsidian_buffer
    then
      local ws = api.find_workspace(path)
      if ws and filetypes.extension(path) ~= "base" and filetypes.is_note(path, ws) then
        local opts = api._workspace_opts(ws).diagnostics
        if opts.enabled then
          items = require("obsidian.diagnostics").collect(buf, opts.rules or {})
          -- Neovim gives document pulls precedence for attached buffers.
          if opts.workspace and vim.endswith(path, ".md") then
            vim.list_extend(
              items,
              require("obsidian.diagnostics.workspace").broken_links(
                require("obsidian.document").get(buf),
                path,
                tostring(ws.root)
              )
            )
          end
        end
      end
    end
  end
  reply(nil, { kind = "full", items = items })
end
