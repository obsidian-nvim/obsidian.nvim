---@param parsed obsidian.uri.Parsed
---@return obsidian.uri.Operation
return function(parsed)
  require("obsidian.picker").grep_notes { query = parsed.query, dir = require("obsidian.workspace").current().root }
  return { interactive = true }
end
