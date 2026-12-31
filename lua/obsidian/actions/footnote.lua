local api = require "obsidian.api"
local footnote = require "obsidian.markdown.footnote"
local log = require "obsidian.log"
local footnotes = require "obsidian.note.footnotes"
local picker = require "obsidian.picker"
local Pos = require "obsidian.pos"
local Range = require "obsidian.range"

local M = {}

---Prompt for a definition in the originating buffer.
---@param id? string
---@param bufnr? integer
---@param restore_cursor? [integer, integer] Completion cursor, if invoked by completion.
function M.create(id, bufnr, restore_cursor)
  if not bufnr or bufnr == 0 then
    bufnr = vim.api.nvim_get_current_buf()
  end
  local name = vim.api.nvim_buf_get_name(bufnr)
  local function source_available()
    return vim.api.nvim_buf_is_loaded(bufnr) and vim.api.nvim_buf_get_name(bufnr) == name
  end
  local function restore()
    if restore_cursor and vim.api.nvim_get_current_buf() == bufnr then
      if pcall(vim.api.nvim_win_set_cursor, 0, restore_cursor) then
        vim.cmd "startinsert!"
      end
    end
  end

  if not id or id == "" then
    id = api.input "Footnote id"
    if not id or id == "" then
      return log.warn "Aborted"
    end
  end
  if not source_available() then
    return log.warn "Footnote source is no longer available"
  end
  local problem = footnotes.check_insert(bufnr, id)
  if problem then
    restore()
    return log.info("%s", problem)
  end
  local text = api.input(footnote.reference(id))
  if not text then
    restore()
    return log.warn "Aborted"
  end
  if not source_available() then
    return log.warn "Footnote source is no longer available"
  end
  local ok, err = footnotes.insert(bufnr, { id = id, text = text })
  restore()
  if not ok then
    log.warn("%s", err)
  end
end

---Select a definition. Without a callback, jump in the originating window.
---@param bufnr? integer
---@param on_choice? fun(def: obsidian.markdown.Footnote?)
function M.pick(bufnr, on_choice)
  if not bufnr or bufnr == 0 then
    bufnr = vim.api.nvim_get_current_buf()
  end
  local win = vim.api.nvim_get_current_win()
  local tick = vim.api.nvim_buf_get_changedtick(bufnr)
  local defs = footnotes.list(bufnr, { role = "definition" })
  if #defs == 0 then
    if on_choice then
      return on_choice(nil)
    end
    return log.info "No footnotes in current note"
  end

  local lines = require("obsidian.document").get(bufnr).lines
  ---@type integer?
  local preview
  picker.select(defs, {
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
    if def and (not vim.api.nvim_buf_is_loaded(bufnr) or vim.api.nvim_buf_get_changedtick(bufnr) ~= tick) then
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

return M
