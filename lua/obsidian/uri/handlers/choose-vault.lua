---@param _parsed obsidian.uri.Parsed
---@return obsidian.uri.Operation
return function(_parsed)
  require("obsidian.picker").workspaces()
  return { interactive = true }
end
