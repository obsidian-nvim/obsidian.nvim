local api = require "obsidian.api"
local attachment = require "obsidian.attachment"
local parse_refs = require "obsidian.parse.refs"
local uri = require "obsidian.uri"
local note_target = require "obsidian.lsp.note_target"

local M = {}
local windows = {}
local requests = {}

--- Open a real note buffer in a persistent float, or use the normal LSP hover.
M.hover = function()
  local source_win = vim.api.nvim_get_current_win()
  local source_buf = vim.api.nvim_get_current_buf()
  local cursor = vim.api.nvim_win_get_cursor(source_win)
  local existing = windows[source_win]
  if existing and vim.api.nvim_win_is_valid(existing.win) then
    if existing.buf == source_buf and vim.deep_equal(existing.cursor, cursor) then
      vim.api.nvim_set_current_win(existing.win)
      return
    end
  end
  requests[source_win] = (requests[source_win] or 0) + 1
  local request = requests[source_win]

  local ref_text = api.cursor_link()
  local ref = ref_text and parse_refs.parse(ref_text)
  if not ref or (ref.kind ~= "wiki" and ref.kind ~= "markdown") then
    return vim.lsp.buf.hover()
  end
  local location = vim.uri_decode(ref.target)
  if uri.is_uri(location) or attachment.is_attachment_path(location) then
    return vim.lsp.buf.hover()
  end

  note_target.resolve(location, ref.anchor, ref.block, source_buf, function(note, section)
    -- An asynchronous result must not create a float in a different context.
    if
      requests[source_win] ~= request
      or not vim.api.nvim_win_is_valid(source_win)
      or vim.api.nvim_get_current_win() ~= source_win
      or vim.api.nvim_win_get_buf(source_win) ~= source_buf
      or not vim.deep_equal(vim.api.nvim_win_get_cursor(source_win), cursor)
    then
      return
    end
    if not note or not note.path then
      vim.lsp.buf.hover()
      return
    end

    local buf = vim.fn.bufadd(tostring(note.path))
    vim.fn.bufload(buf)
    local width = math.max(1, math.min(100, vim.o.columns - 4))
    local height = math.max(1, math.min(20, vim.o.lines - 4))
    local win = vim.api.nvim_open_win(buf, false, {
      relative = "cursor",
      row = 1,
      col = 0,
      width = width,
      height = height,
      border = "rounded",
      style = "minimal",
    })
    if section then
      vim.api.nvim_win_set_cursor(win, { section.range.start_row + 1, 0 })
    end
    windows[source_win] = { win = win, buf = source_buf, cursor = cursor }
  end)
end

return M
