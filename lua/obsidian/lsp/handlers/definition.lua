local vim_uri = require("obsidian.compat").uri
local api = require "obsidian.api"
local Range = require "obsidian.range"
local Workspace = require "obsidian.workspace"

---@param params lsp.DefinitionParams
---@param handler fun(_:any, locations: lsp.Location[])
return function(params, handler)
  local bufnr = vim_uri.to_buf(params.textDocument.uri)
  local ref = api.cursor_ref(bufnr, params.position)
  if ref then
    return require("obsidian.lsp.handlers._definition").follow_link(ref, handler, bufnr)
  end

  local timestamp, ws = require("obsidian.frontmatter.date").at_cursor(bufnr, params.position)
  if not timestamp or not ws or not Workspace.options(ws).daily_notes.enabled then
    return handler(nil, {})
  end

  local daily = require "obsidian.daily"
  local path = daily.daily_note_path(timestamp, nil, ws)
  if path:is_file() then
    local range = Range.to_lsp(Range.new(0, 0, 0, 0), "utf-8")
    return handler(nil, { { uri = vim_uri.from_fname(tostring(path)), range = range } })
  end
  if api.confirm(("Create daily note for %s?"):format(os.date("%Y-%m-%d", timestamp))) ~= "Yes" then
    return handler(nil, {})
  end
  local note = daily.daily { date = timestamp, workspace = ws }
  note:write()
  return handler(nil, { note:_location() })
end
