local types = require "obsidian.frontmatter.types"
local M = {}

--- Parse a local calendar day, rejecting dates that os.time would normalize.
function M.timestamp(value)
  if type(value) ~= "string" then
    return
  end
  local year, month, day = value:match "^(%d%d%d%d)%-(%d%d)%-(%d%d)$"
  if not year then
    return
  end
  local ok, timestamp = pcall(os.time, {
    year = math.floor(tonumber(year) or 0),
    month = math.floor(tonumber(month) or 0),
    day = math.floor(tonumber(day) or 0),
    hour = 12,
  })
  if ok and timestamp and os.date("%Y-%m-%d", timestamp) == value then
    return timestamp
  end
end

function M.at_cursor(buf, position)
  local field, dir, kind = types.at(buf, position.line)
  if kind ~= "date" or not field.scalar then
    return
  end
  local first, last = field.scalar.start_col, field.scalar.end_col
  local line = vim.api.nvim_buf_get_lines(buf, position.line, position.line + 1, false)[1] or ""
  if line:sub(first + 1, last):match [[^(["']).*%1$]] then
    first, last = first + 1, last - 1
  end
  if position.character >= first and position.character < last and line:sub(first + 1, last) == field.value then
    return M.timestamp(field.value), dir
  end
end

return M
