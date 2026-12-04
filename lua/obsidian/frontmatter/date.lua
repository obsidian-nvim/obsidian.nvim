local date = require "obsidian.date"
local types = require "obsidian.frontmatter.types"
local M = {}

--- Reject non-ISO values and impossible calendar days normalized by os.time.
---@param value any
---@return integer?
function M.timestamp(value)
  local day = type(value) == "string" and date.parse(value, "YYYY-MM-DD")
  if day then
    local timestamp = os.time { year = day.year, month = day.month, day = day.day, hour = 12 }
    if timestamp and os.date("%Y-%m-%d", timestamp) == value then
      return timestamp
    end
  end
end

---@param buf integer
---@param position lsp.Position
---@return integer?, obsidian.Workspace?
function M.at_cursor(buf, position)
  local field, ws = types.scalar_at(buf, position.line)
  if field and field.type == "date" and field.scalar then
    if position.character >= field.scalar.start_col and position.character < field.scalar.end_col then
      return M.timestamp(field.value), ws
    end
  end
end

return M
