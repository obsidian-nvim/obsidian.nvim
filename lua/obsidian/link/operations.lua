local vim_uri = require("obsidian.compat").uri
local Path = require "obsidian.path"
local Range = require "obsidian.range"
local Section = require "obsidian.section"

local M = {}

---Replace a range with formatted link text.
---@param bufnr integer
---@param range obsidian.Range
---@param text string
function M.replace(bufnr, range, text)
  local in_table = Section._is_table_row(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), range.start_row)
  text = M._prepare_text(text, in_table)
  vim.api.nvim_buf_set_text(bufnr, range.start_row, range.start_col, range.end_row, range.end_col, { text })
end

---@param text string
---@param in_table boolean
---@return string
function M._prepare_text(text, in_table)
  if not in_table then
    return text
  end
  return (text:gsub("\\?|", "\\|"))
end

---@param bufnr integer
---@param pos obsidian.Pos
---@param text string
function M.insert(bufnr, pos, text)
  M.replace(bufnr, Range.new(pos.row, pos.col, pos.row, pos.col), text)
end

---Replace a parsed link with its display text.
---@param bufnr integer
---@param ref obsidian.parse.Ref
---@return string? display_text
function M.unlink(bufnr, ref)
  if ref.kind ~= "wiki" and ref.kind ~= "markdown" and ref.kind ~= "autolink" then
    return
  end

  local display_text = ref.label
  if not display_text or display_text == "" then
    local target = vim_uri.decode(ref.target)
    display_text = Path.new(target).stem
    if not display_text or display_text == "" then
      display_text = Path.buffer(bufnr).stem
    end
  end
  if not display_text or display_text == "" then
    return
  end

  M.replace(bufnr, ref.range, display_text)
  return display_text
end

return M
