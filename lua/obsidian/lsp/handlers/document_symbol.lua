local vim_uri = require("obsidian.compat").uri
local Note = require "obsidian.note"
local Range = require "obsidian.range"

---@param params lsp.DocumentSymbolParams
return function(params, handler)
  ---@type lsp.DocumentSymbol[]
  local symbols = {}

  local bufnr = vim_uri.to_buf(params.textDocument.uri)
  local note = Note.get(bufnr, { collect_sections = true })
  local path = note.path
  if not path then
    return handler(nil, symbols)
  end

  for _, section in ipairs(note.sections or {}) do
    if section.header then
      symbols[#symbols + 1] = {
        name = string.rep("#", section.level) .. " " .. section.header,
        kind = 1,
        filename = path.filename,
        range = Range.to_lsp(section.range, "utf-8"),
        selectionRange = Range.to_lsp(section.heading_range, "utf-8"),
      }
    end
  end

  handler(nil, symbols)
end
