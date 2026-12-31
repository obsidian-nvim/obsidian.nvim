local footnote = require "obsidian.markdown.footnote"
local log = require "obsidian.log"
local Pos = require "obsidian.pos"
local Range = require "obsidian.range"

local M = {}

---@param bufnr? integer
---@return integer
local function source_buffer(bufnr)
  if not bufnr or bufnr == 0 then
    return vim.api.nvim_get_current_buf()
  end
  return bufnr
end

---@param bufnr integer
---@param name string
---@return boolean
local function same_source(bufnr, name)
  return vim.api.nvim_buf_is_loaded(bufnr) and vim.api.nvim_buf_get_name(bufnr) == name
end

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
local function check_insert(bufnr, id)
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
  local err = check_insert(bufnr, def.id)
  if err then
    return false, err
  end
  M.append_definition(bufnr, def.id, def.text)
  return true
end

---Prompt for a footnote definition in the specified buffer (default: current).
---If `id` is omitted, prompt for it first. Use `note.insert_footnote` to skip prompts.
---
---```lua
---require('obsidian').note.create_footnote({ id = 'src' })
---```
---@param opts? { bufnr?: integer, id?: string }
function M.create(opts)
  opts = opts or {}
  local bufnr = source_buffer(opts.bufnr)
  if not vim.api.nvim_buf_is_loaded(bufnr) then
    return log.warn "Footnote source is no longer available"
  end
  local name = vim.api.nvim_buf_get_name(bufnr)
  local input = require("obsidian.api").input
  local id = opts.id
  if not id or id == "" then
    id = input "Footnote id"
    if not id or id == "" then
      return log.warn "Aborted"
    end
    if not same_source(bufnr, name) then
      return log.warn "Footnote source is no longer available"
    end
  end
  local problem = check_insert(bufnr, id)
  if problem then
    return log.info("%s", problem)
  end
  local text = input(footnote.reference(id))
  if not text then
    return log.warn "Aborted"
  end
  if not same_source(bufnr, name) then
    return log.warn "Footnote source is no longer available"
  end
  local ok, err = M.insert(bufnr, { id = id, text = text })
  if not ok then
    log.warn("%s", err)
  end
end

---Follow a reference to its definition, or the definition back to its first
---reference. Offer to create a missing definition, never guess between duplicates.
---@param bufnr integer
---@param id string
---@param pos obsidian.Pos
---@return obsidian.markdown.Footnote?
function M.follow(bufnr, id, pos)
  local definition, first_ref
  for _, item in ipairs(M.list(bufnr, { id = id })) do
    if item.role == "definition" then
      if definition then
        log.warn("Multiple definitions for footnote [^%s]", id)
        return
      end
      definition = item
    elseif not first_ref then
      first_ref = item
    end
  end
  if not definition then
    M.create { bufnr = bufnr, id = id }
    return
  end
  if not Range.contains_pos(definition.range, pos) then
    return definition
  end
  if not first_ref then
    log.info("No references found for footnote [^%s]", id)
  end
  return first_ref
end

---Pick a definition. By default jump in the originating window. A callback
---replaces the jump and receives nil for cancellation, no matches or stale text.
---
---```lua
---vim.keymap.set('n', '<leader>of', require('obsidian').note.pick_footnote)
---```
---@param opts? { bufnr?: integer }
---@param on_choice? fun(def: obsidian.markdown.Footnote?)
function M.pick(opts, on_choice)
  local bufnr = source_buffer(opts and opts.bufnr)
  local win = vim.api.nvim_get_current_win()
  local name = vim.api.nvim_buf_get_name(bufnr)
  local tick = vim.api.nvim_buf_get_changedtick(bufnr)
  local defs = M.list(bufnr, { role = "definition" })
  if #defs == 0 then
    if on_choice then
      return on_choice(nil)
    end
    return log.info "No footnotes in current note"
  end

  local lines = require("obsidian.document").get(bufnr).lines
  ---@type integer?
  local preview
  require("obsidian.picker").select(defs, {
    prompt = "Footnotes",
    format_item = function(def)
      return footnote.definition(def.id, def.text)
    end,
    preview_item = function(def)
      if not preview or not vim.api.nvim_buf_is_valid(preview) then
        preview = vim.api.nvim_create_buf(false, true)
        vim.bo[preview].bufhidden = "wipe"
        vim.api.nvim_buf_set_lines(preview, 0, -1, false, lines)
        vim.bo[preview].filetype = "markdown"
      end
      return { buf = preview, pos = Pos.to_cursor(Range.start_pos(def.range)) }
    end,
  }, function(items)
    local def = items[1]
    if def and (not same_source(bufnr, name) or vim.api.nvim_buf_get_changedtick(bufnr) ~= tick) then
      log.warn "Note changed while picking a footnote"
      def = nil
    end
    if on_choice then
      return on_choice(def)
    end
    if def and vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == bufnr then
      vim.api.nvim_win_set_cursor(win, Pos.to_cursor(Range.start_pos(def.range)))
    end
  end)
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
  bufnr = source_buffer(bufnr)
  old_id = old_id:gsub("^%^", "")
  new_id = vim.trim(new_id):gsub("^%^", "")
  if not footnote.valid_id(new_id) then
    return util.fail(('Invalid footnote name "%s"'):format(new_id), callback)
  end
  if new_id == old_id then
    log.info "Identical name"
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
