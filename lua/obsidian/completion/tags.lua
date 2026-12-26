local completion_util = require "obsidian.completion.util"

local M = {}

local TagCharsOptional = "[%w\128-\244_/-]*"

---@type { pattern: string, offset: integer }[]
local TAG_PATTERNS = {
  { pattern = "[%s%(]#" .. TagCharsOptional .. "$", offset = 2 },
  { pattern = "^#" .. TagCharsOptional .. "$", offset = 1 },
}

---@param input string
---@return string?
M.find_tags_start = function(input)
  for _, pattern in ipairs(TAG_PATTERNS) do
    local match = string.match(input, pattern.pattern)
    if match then
      return string.sub(match, pattern.offset + 1)
    end
  end
end

---Markdown hashtags only. YAML tag values use the property target instead.
---@param request obsidian.completion.Request
---@param opts { allow_empty: boolean? }|?
---@return boolean, string?
M.can_complete = function(request, opts)
  local search = M.find_tags_start(request.cursor_before_line)
  if search == nil or (search == "" and not (opts and opts.allow_empty)) then
    return false
  end

  local trigger_end = #request.cursor_before_line
  if completion_util.trigger_is_excluded(request, trigger_end - #search - 1, trigger_end) then
    return false
  end
  return true, search
end

return M
