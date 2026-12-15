local api = require "obsidian.api"
local search = require "obsidian.search"
local Note = require "obsidian.note"

local M = {}

--- Resolve a note link to a note and, when requested, a section. Loaded buffers
--- take precedence over disk so the section and contents share a snapshot.
---@param location string
---@param anchor_link string|?
---@param block_link string|?
---@param source_buf integer
---@param callback fun(note: obsidian.Note|?, section: obsidian.Section|?)
M.resolve = function(location, anchor_link, block_link, source_buf, callback)
  anchor_link = anchor_link and vim.uri_decode(anchor_link) or nil
  block_link = block_link and vim.uri_decode(block_link) or nil
  ---@type obsidian.note.LoadOpts
  local opts = { collect_anchor_links = anchor_link ~= nil, collect_blocks = block_link ~= nil, max_lines = 2147483647 }
  local function choose(notes)
    if not vim.api.nvim_buf_is_valid(source_buf) then
      callback(nil, nil)
      return
    end
    for _, note in ipairs(notes) do
      local buf = note.path and vim.fn.bufnr(tostring(note.path)) or -1
      if buf ~= -1 and vim.api.nvim_buf_is_loaded(buf) then
        note = Note.from_buffer(buf, opts)
      end
      local target
      if block_link then
        target = note:resolve_block(block_link)
      elseif anchor_link then
        target = note:resolve_anchor_link(anchor_link)
      end
      if (not block_link and not anchor_link) or (target and target.section) then
        callback(note, target and target.section or nil)
        return
      end
    end
    callback(nil, nil)
  end

  if location == "" then
    local note = api.current_note(source_buf, opts)
    choose(note and { note } or {})
    return
  end

  local source = vim.api.nvim_buf_get_name(source_buf)
  search.resolve_note_async(location, choose, {
    dir = api.resolve_workspace_dir(source ~= "" and source or nil),
    buf_dir = source ~= "" and vim.fs.dirname(source) or nil,
    notes = opts,
  })
end

return M
