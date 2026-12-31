local Range = require "obsidian.range"
local refs = require "obsidian.parse.refs"

local M = {}

---@alias obsidian.markdown.FootnoteRole "reference"|"definition"

---@class obsidian.markdown.Footnote
---@field id string Bare ID, without `^`.
---@field role obsidian.markdown.FootnoteRole
---@field range obsidian.Range The `[^id]` marker, excluding any colon.
---@field id_range obsidian.Range
---@field text? string Definition text on the introducing line.
---@field text_range? obsidian.Range

---Whether an ID can be used to author a new footnote.
---@param id string
---@return boolean
function M.valid_id(id)
  return id:match "^[^%]%[%s%^]+$" ~= nil
end

---@param id string
---@return string
function M.reference(id)
  return "[^" .. id .. "]"
end

---Format a definition, indenting continuation lines.
---@param id string
---@param text string
---@return string
function M.definition(id, text)
  return M.reference(id) .. ": " .. text:gsub("\n", "\n    ")
end

---@param marker obsidian.Range
---@return obsidian.Range
function M._id_range(marker)
  return Range.new(marker.start_row, marker.start_col + 2, marker.end_row, marker.end_col - 1)
end

---Use the link scanner's precedence: `[[^id]]` is a wiki link, not a footnote.
---@param document obsidian.parse.Document
---@param row integer
---@return obsidian.markdown.Footnote[]
function M._on_row(document, row)
  local line = document.lines[row + 1]
  if not line or not line:find("[^", 1, true) then
    return {}
  end
  local items = {}
  for _, ref in ipairs(refs.on_row(document, row)) do
    if ref.kind == "footnote" then
      local r = ref.range
      ---@type obsidian.markdown.Footnote
      local item = {
        id = ref.target,
        role = "reference",
        range = r,
        id_range = M._id_range(r),
      }
      if r.start_col == 0 and line:sub(r.end_col + 1, r.end_col + 1) == ":" then
        local first = line:find("%S", r.end_col + 2) or #line + 1
        item.role = "definition"
        item.text = line:sub(first)
        item.text_range = Range.new(row, first - 1, row, #line)
      end
      items[#items + 1] = item
    end
  end
  return items
end

---Return the footnote marker containing a zero-based byte position.
---
---```lua
---local footnote = require('obsidian').markdown.footnote
---local item = footnote.at(0, { row = 0, col = 4 })
---```
---@param src integer|string Loaded buffer (0 for current) or exact path.
---@param pos obsidian.Pos
---@return obsidian.markdown.Footnote?
function M.at(src, pos)
  local document = require("obsidian._source").document(src)
  if document then
    for _, item in ipairs(M._on_row(document, pos.row)) do
      if Range.contains_pos(item.range, pos) then
        return item
      end
    end
  end
end

return M
