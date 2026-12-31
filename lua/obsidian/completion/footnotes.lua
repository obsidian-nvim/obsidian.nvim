local completion_util = require "obsidian.completion.util"

local M = {}

---Check if a footnote completion request can/should be carried out. Returns a
---boolean and, if true, the search term and the column indices of where the
---completion items should be inserted.
---
---@param request obsidian.completion.Request
---@return boolean can_complete
---@return string|? term
---@return integer|? insert_start 0-indexed
---@return integer|? insert_end 0-indexed, exclusive
M.can_complete = function(request)
  local before = request.cursor_before_line

  -- An unclosed "[^..." immediately before the cursor.
  local m_start = before:find "%[%^[^%]%[%s]*$"
  if not m_start then
    return false
  end

  -- "[[^..." is a wiki-style block link, not a footnote.
  if m_start > 1 and before:sub(m_start - 1, m_start - 1) == "[" then
    return false
  end

  local term = before:sub(m_start + 2)
  if completion_util.trigger_is_excluded(request, m_start - 1, request.character) then
    return false
  end

  -- If the cursor is right before a closing bracket, replace it as well.
  local insert_end = request.character
  if request.cursor_after_line:sub(1, 1) == "]" then
    insert_end = insert_end + 1
  end

  return true, term, m_start - 1, insert_end
end

---Continue an accepted completion, restoring insert mode only in its source.
---@param id? string
---@param bufnr? integer
---@param cursor? [integer, integer]
function M.create(id, bufnr, cursor)
  if not bufnr or bufnr == 0 then
    bufnr = vim.api.nvim_get_current_buf()
  end
  local win = vim.api.nvim_get_current_win()
  local name = vim.api.nvim_get_current_buf() == bufnr and vim.api.nvim_buf_get_name(bufnr) or nil
  require("obsidian.note.footnotes").create { bufnr = bufnr, id = id }
  if
    cursor
    and vim.api.nvim_get_current_win() == win
    and vim.api.nvim_get_current_buf() == bufnr
    and vim.api.nvim_buf_get_name(bufnr) == name
    and pcall(vim.api.nvim_win_set_cursor, win, cursor)
  then
    vim.cmd "startinsert!"
  end
end

return M
