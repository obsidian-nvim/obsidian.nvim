local BufferDocument = require "obsidian.document"
local Document = require "obsidian.parse.document"
local Range = require "obsidian.range"
local list_items = require "obsidian.parse.line.list_items"

local M = {}

---@alias obsidian.outline.Direction "above"|"below"
---@alias obsidian.outline.Mode "i"|"n"

---@param prefix string
---@param above boolean
---@param current string? Replacement for an empty item.
function M._insert(prefix, above, current)
  local row = vim.api.nvim_win_get_cursor(0)[1] - 1
  if current then
    vim.api.nvim_buf_set_lines(0, row, row + 1, false, { current, "" })
  else
    local at = above and row or row + 1
    vim.api.nvim_buf_set_lines(0, at, at, false, { prefix })
  end
  vim.api.nvim_win_set_cursor(0, { row + (above and 1 or 2), #prefix })
end

---Continue a Markdown list above or below the cursor. In insert mode, only
---continue at the end of the line and leave the completion menu alone.
---@param direction obsidian.outline.Direction? Defaults to "below".
---@param mode obsidian.outline.Mode? Defaults to the current mode.
function M.continue(direction, mode)
  mode = mode or (vim.fn.mode():sub(1, 1) == "i" and "i" or "n")
  local above = mode == "n" and direction == "above"
  local count = mode == "n" and vim.v.count or 0
  local cursor = vim.api.nvim_win_get_cursor(0)
  local row, col = cursor[1] - 1, cursor[2]
  local line = vim.api.nvim_get_current_line()

  local item
  if Obsidian.opts.outline.enabled and count == 0 and vim.bo.modifiable then
    if mode == "n" or (col == #line and vim.fn.pumvisible() == 0) then
      item = list_items.parse(line)
    end
  end
  if item then
    local marker = Range.new(row, item.marker_col, row, item.marker_col + #item.marker)
    if BufferDocument.get(0):intersects(marker, Document.BODY_EXCLUSIONS) then
      item = nil
    end
  end
  if not item then
    local key = mode == "i" and "\r" or (above and "O" or "o")
    vim.api.nvim_feedkeys((count > 0 and tostring(count) or "") .. key, "ni", false)
    return
  end

  local indent = line:sub(1, item.indent)
  local padding = item.padding ~= "" and item.padding or " "
  local prefix, current = "", nil
  if not above and item.text == "" then
    current = item.task_state and (indent .. item.marker .. padding) or indent
  else
    local marker = item.marker
    if not above and item.number and item.delimiter then
      marker = (item.number + 1) .. item.delimiter
    end
    prefix = indent .. marker .. padding .. (item.task_state and "[ ] " or "")
  end

  if mode == "i" then
    M._insert(prefix, above, current)
  else
    -- Apply the edit in Insert mode so the marker and subsequent input undo together.
    local cmd = ('i<Cmd>lua require("obsidian.outline")._insert(%q, %s, %s)<CR>'):format(
      prefix,
      tostring(above),
      current and string.format("%q", current) or "nil"
    )
    vim.api.nvim_feedkeys(vim.keycode(cmd), "ni", false)
  end
end

return M
