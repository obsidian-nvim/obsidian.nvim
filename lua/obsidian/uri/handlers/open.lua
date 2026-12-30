local Note = require "obsidian.note"

---@param _parsed obsidian.uri.Parsed
---@param path obsidian.Path|?
---@return obsidian.uri.Operation
return function(_parsed, path)
  if not path then
    return {}
  end
  if not require("obsidian._source").exists(path) then
    error(("Note not found: %s"):format(path), 0)
  end
  return { note = Note.get(path) }
end
