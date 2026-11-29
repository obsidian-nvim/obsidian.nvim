local log = require "obsidian.log"
local paste = require "obsidian.paste"

---@param data obsidian.commands.Args
return function(data)
  local kind = vim.trim(data.args)
  if kind == "" then
    return paste.paste()
  end
  local kinds = vim.tbl_values(paste.Kind)
  if not vim.list_contains(kinds, kind) then
    table.sort(kinds)
    return log.err("Invalid paste kind '%s', expected one of: %s", kind, table.concat(kinds, ", "))
  end
  return paste.paste {
    kind = kind --[[@as obsidian.paste.Kind]],
  }
end
