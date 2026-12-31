-- Compatibility for 3.x callers using one-based lines and marker columns.
local footnote = require "obsidian.markdown.footnote"
local footnotes = require "obsidian.note.footnotes"

local M = {}

---@class obsidian.footnote.Definition
---@field id string
---@field lnum integer 1-indexed line number
---@field text string

---@class obsidian.footnote.Ref
---@field lnum integer 1-indexed line number
---@field start_col integer 0-indexed start column
---@field end_col integer 0-indexed exclusive end column

---@param line string
---@return string? id
---@return string? text
function M.parse_definition(line)
  local document = require("obsidian.parse.document").parse { line }
  local item = footnote._on_row(document, 0)[1]
  if item and item.role == "definition" then
    return item.id, item.text
  end
end

---@param bufnr? integer
---@return obsidian.footnote.Definition[]
function M.definitions(bufnr)
  ---@type obsidian.footnote.Definition[]
  local defs = {}
  for _, item in ipairs(footnotes.list(bufnr or 0, { role = "definition" })) do
    defs[#defs + 1] = { id = item.id, lnum = item.range.start_row + 1, text = item.text or "" }
  end
  return defs
end

---@param bufnr integer?
---@param id string
---@return obsidian.footnote.Definition?
function M.find_definition(bufnr, id)
  for _, def in ipairs(M.definitions(bufnr)) do
    if def.id == id then
      return def
    end
  end
end

---@param bufnr integer?
---@param id string
---@return obsidian.footnote.Ref[]
function M.find_refs(bufnr, id)
  return vim.tbl_map(function(item)
    local r = item.range
    return { lnum = r.start_row + 1, start_col = r.start_col, end_col = r.end_col }
  end, footnotes.list(bufnr or 0, { id = id }))
end

M.insert_definition = footnotes.append_definition

---@param id? string
---@param bufnr? integer
---@param restore_cursor? [integer, integer]
function M.create(id, bufnr, restore_cursor)
  if restore_cursor then
    return require("obsidian.completion.footnotes").create(id, bufnr, restore_cursor)
  end
  return footnotes.create { id = id, bufnr = bufnr }
end

---@param bufnr? integer
function M.pick(bufnr)
  return footnotes.pick { bufnr = bufnr }
end

M.rename = footnotes.rename

return M
