local footnote = require "obsidian.markdown.footnote"
local Range = require "obsidian.range"

local M = {}

---Return footnote markers in document order, including duplicate definitions.
---
---```lua
---local note = require('obsidian').note
---local defs = note.footnotes(0, { role = 'definition' })
---local mentions = note.footnotes(0, { id = 'src', role = 'reference' })
---```
---@param src integer|string Loaded buffer (0 for current) or exact path.
---@param opts? { id?: string, role?: obsidian.markdown.FootnoteRole }
---@return obsidian.markdown.Footnote[]
function M.list(src, opts)
  opts = opts or {}
  local document = require("obsidian._source").document(src)
  local items = {}
  if document then
    for row = 0, #document.lines - 1 do
      for _, item in ipairs(footnote._on_row(document, row)) do
        if (not opts.id or item.id == opts.id) and (not opts.role or item.role == opts.role) then
          items[#items + 1] = item
        end
      end
    end
  end
  return items
end

---Check before prompting, then again against the latest revision before inserting.
---@param bufnr integer
---@param id string
---@return string? error
function M.check_insert(bufnr, id)
  if not footnote.valid_id(id) then
    return ('Invalid footnote name "%s"'):format(id)
  end
  local existing = M.list(bufnr, { id = id, role = "definition" })[1]
  if existing then
    return ("Footnote [^%s] already defined on line %d"):format(id, existing.range.start_row + 1)
  end
end

---@param bufnr integer
---@param id string
---@param text string
function M.append_definition(bufnr, id, text)
  local last = vim.api.nvim_buf_get_lines(bufnr, -2, -1, true)[1]
  local lines = vim.split(footnote.definition(id, text), "\n", { plain = true })
  if last and vim.trim(last) ~= "" then
    table.insert(lines, 1, "")
  end
  vim.api.nvim_buf_set_lines(bufnr, -1, -1, true, lines)
end

---Append one definition without prompting or saving. Existing references are allowed.
---@param bufnr integer
---@param def { id: string, text: string }
---@return boolean inserted
---@return string? error
function M.insert(bufnr, def)
  local err = M.check_insert(bufnr, def.id)
  if err then
    return false, err
  end
  M.append_definition(bufnr, def.id, def.text)
  return true
end

---Rename references and definitions in this buffer only. Use `apply = false`
---with a callback to preview a named note's edits instead of applying them.
---@param bufnr integer
---@param old_id string
---@param new_id string
---@param opts? obsidian.rename.Opts|obsidian.rename.Callback
---@param callback? obsidian.rename.Callback
function M.rename(bufnr, old_id, new_id, opts, callback)
  local util = require "obsidian.util.rename"
  opts, callback = util.args(opts, callback)
  if not opts then
    return
  end
  if bufnr == 0 then
    bufnr = vim.api.nvim_get_current_buf()
  end
  old_id = old_id:gsub("^%^", "")
  new_id = vim.trim(new_id):gsub("^%^", "")
  if not footnote.valid_id(new_id) then
    return util.fail(('Invalid footnote name "%s"'):format(new_id), callback)
  end
  if new_id == old_id then
    require("obsidian.log").info "Identical name"
    return util.finish(opts, callback, nil)
  end

  ---@type lsp.TextEdit[]
  local edits = {}
  for _, item in ipairs(M.list(bufnr)) do
    if item.id == new_id then
      return util.fail(('Footnote "[^%s]" already exists in this note'):format(new_id), callback)
    elseif item.id == old_id then
      edits[#edits + 1] = { range = Range.to_lsp(item.id_range, "utf-8"), newText = new_id }
    end
  end
  if #edits == 0 then
    return util.finish(opts, callback, nil)
  end
  -- An unnamed buffer has no unique file URI. Never route its edits through file://.
  local path = vim.api.nvim_buf_get_name(bufnr)
  if path == "" then
    if opts.apply == false then
      return util.fail("Cannot preview a workspace edit for an unnamed note", callback)
    end
    vim.lsp.util.apply_text_edits(edits, bufnr, "utf-8")
    return util.finish(opts, callback, nil)
  end
  util.finish(opts, callback, util.to_workspace_edit { [path] = edits })
end

return M
