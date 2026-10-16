local vim_uri = require("obsidian.compat").uri
local api = require("obsidian").api
local daily = require "obsidian.daily"
local date_property = require "obsidian.frontmatter.date"

---@param params lsp.DefinitionParams
---@param handler fun(_:any, locations: lsp.Location[])
return function(params, handler)
  local bufnr = vim_uri.to_buf(params.textDocument.uri)
  local ref = api.cursor_ref(bufnr, params.position)

  if ref then
    return require("obsidian.lsp.handlers._definition").follow_link(ref, handler, bufnr)
  end

  if Obsidian.opts.daily_notes.enabled then
    local timestamp, dir = date_property.at_cursor(bufnr, params.position)
    if timestamp then
      local path = daily.daily_note_path(timestamp, dir)
      if not path:is_file() then
        if api.confirm(("Create daily note for %s?"):format(os.date("%Y-%m-%d", timestamp))) ~= "Yes" then
          return handler(nil, {})
        end
        daily.daily({ date = timestamp, dir = dir }):write()
      end
      return handler(nil, {
        {
          uri = vim_uri.from_fname(tostring(path)),
          range = {
            start = { line = 0, character = 0 },
            ["end"] = { line = 0, character = 0 },
          },
        },
      })
    end
  end
  return handler(nil, {})
end
