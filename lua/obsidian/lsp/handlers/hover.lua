local api = require "obsidian.api"
local util = require "obsidian.util"
local search = require "obsidian.search"
local attachment = require "obsidian.attachment"
local parse_block_id = require "obsidian.parse.block_id"
local parse_refs = require "obsidian.parse.refs"
local uri = require "obsidian.uri"
local resolvers = require "obsidian.resolvers"
local note_target = require "obsidian.lsp.note_target"

---@param note obsidian.Note
---@param label string|?
---@param section obsidian.Section|?
---@param callback fun(contents: string)
local function note_preview(note, label, section, callback)
  local ctx = { scope = "lsp.hover", note = note, label = label, section = section }
  resolvers.resolve("note_preview", ctx, function(result)
    callback(type(result) == "string" and result or resolvers.default_note_preview(ctx))
  end)
end

---@param location string
---@param label string|?
---@param anchor_link string|?
---@param block_link string|?
---@param source_buf integer
---@param callback fun(contents: string|?)
local function preview_link(location, label, anchor_link, block_link, source_buf, callback)
  local is_uri, scheme = uri.is_uri(location)
  if is_uri then
    if scheme == "http" or scheme == "https" then
      util.fetch_url_markdown(location, function(lines, err)
        callback(not err and table.concat(lines, "\n") or nil)
      end)
    else
      callback("External uri:\n<" .. location .. ">")
    end
    return
  end

  if attachment.is_attachment_path(location) then
    attachment._resolve_async(location, { bufnr = source_buf }, function(path, err)
      callback(not err and path and ("Attachment:\n![[" .. path .. "]]") or nil)
    end)
    return
  end

  note_target.resolve(location, anchor_link, block_link, source_buf, function(note, section)
    if note then
      note_preview(note, label, section, callback)
    else
      callback(nil)
    end
  end)
end

---@param params lsp.HoverParams|?
---@param handler fun(_: any, result: lsp.Hover|?)
return function(params, handler, _)
  local source_buf = params and vim.uri_to_bufnr(params.textDocument.uri) or vim.api.nvim_get_current_buf()
  local position = params and params.position or nil
  local cursor_ref = api.cursor_link(source_buf, position)
  local cursor_tag = api.cursor_tag(source_buf, position)
  local cursor_block
  local row = position and position.line or vim.api.nvim_win_get_cursor(0)[1] - 1
  local line = vim.api.nvim_buf_get_lines(source_buf, row, row + 1, false)[1] or ""
  local cursor_col = position and position.character or vim.api.nvim_win_get_cursor(0)[2]
  for _, block in ipairs(parse_block_id.extract(line)) do
    if block.range.start_col <= cursor_col and cursor_col < block.range.end_col then
      cursor_block = block.raw
      break
    end
  end

  local function respond(contents)
    handler(nil, contents and { contents = contents } or nil)
  end

  if cursor_ref then
    local ref = parse_refs.parse(cursor_ref)
    if not ref then
      respond(nil)
      return
    end

    local location = vim.uri_decode(ref.target)
    if ref.kind == "wiki" or ref.kind == "markdown" then
      preview_link(location, ref.label, ref.anchor, ref.block, source_buf, respond)
    elseif ref.kind == "footnote" then
      local def = require("obsidian.footnotes").find_definition(source_buf, location)
      respond(def and ("[^%s]: %s"):format(def.id, def.text) or "*no footnote definition found*")
    else
      respond(nil)
    end
  elseif cursor_block then
    preview_link("", nil, nil, cursor_block, source_buf, respond)
  elseif cursor_tag then
    search.find_tags_async(cursor_tag, function(tag_locs)
      local notes_lookup = {}
      for _, tag_loc in ipairs(tag_locs) do
        notes_lookup[tostring(tag_loc.note.path)] = true
      end
      respond(string.format("**found in %s notes**", vim.tbl_count(notes_lookup)))
    end, {})
  else
    respond(nil)
  end
end
