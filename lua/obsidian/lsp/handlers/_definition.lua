local vim_uri = require("obsidian.compat").uri
local api = require "obsidian.api"
local log = require "obsidian.log"
local Note = require "obsidian.note"
local Range = require "obsidian.range"
local search = require "obsidian.search"
local link_parser = require "obsidian.link.parser"
local uri_util = require "obsidian.uri"
local attachment = require "obsidian.attachment"

local function open_uri(uri, scheme)
  if scheme == "obsidian" then
    local parsed = uri_util.parse(uri)
    if
      parsed
      and uri_util.is_mutating(parsed)
      and api.confirm(("Run file-modifying URI action? %s"):format(uri)) ~= "Yes"
    then
      return
    end
    uri_util.handle(uri)
  elseif
    vim.list_contains(Obsidian.opts.open.schemes or {}, scheme)
    or api.confirm(("Open external link? %s"):format(uri)) == "Yes"
  then
    vim.ui.open(uri)
  end
end

local function handle_footnote(id, bufnr, cursor_row, callback)
  local footnotes = require "obsidian.footnotes"
  local def = footnotes.find_definition(bufnr, id)
  if not def then
    return footnotes.create(id, bufnr)
  end

  local lnum, col = def.lnum, 0
  if def.lnum == cursor_row then
    -- Already on the definition, jump back to the first reference.
    local refs = vim.tbl_filter(function(ref)
      return ref.lnum ~= def.lnum
    end, footnotes.find_refs(bufnr, id))
    if vim.tbl_isempty(refs) then
      return log.info("No references found for footnote [^%s]", id)
    end
    local ref = refs[1]
    ---@cast ref -nil
    lnum, col = ref.lnum, ref.start_col
  end

  callback(nil, {
    {
      uri = vim_uri.from_fname(vim.api.nvim_buf_get_name(bufnr)),
      range = {
        start = { line = lnum - 1, character = col },
        ["end"] = { line = lnum - 1, character = col },
      },
    },
  })
end

--- Decode only file destinations. An encoded `#` may introduce a fragment,
--- but decoding a URI query here would turn `%26` into a new parameter.
---@param ref obsidian.parse.Ref
---@return string location, string? fragment
local function destination(ref)
  if uri_util.is_uri(ref.target) then
    return ref.target
  end
  local location, anchor, block = link_parser.parse(vim_uri.decode(ref.target))
  if ref.anchor then
    anchor, block = vim_uri.decode(ref.anchor), nil
  elseif ref.block then
    anchor, block = nil, vim_uri.decode(ref.block)
  end
  if anchor or block then
    return location, link_parser.format("", anchor, block)
  end
  return location
end

---@param note obsidian.Note
---@param range? obsidian.Range
---@return lsp.Location
local function note_location(note, range)
  return {
    uri = vim_uri.from_fname(tostring(assert(note.path, "note without path"))),
    range = Range.to_lsp(range or Range.new(0, 0, 0, 0), "utf-8"),
  }
end

---@param notes obsidian.Note[]
---@param location string
---@param fragment? string
---@return lsp.Location[]
local function note_locations(notes, location, fragment)
  if fragment then
    local matches = {}
    for _, note in ipairs(notes) do
      local section = note:resolve_section(fragment)
      if section then
        matches[#matches + 1] = note_location(note, section.range)
      end
    end
    if #matches > 0 then
      return matches
    end
    local target = vim.startswith(fragment, "#^") and fragment:sub(2)
      or require("obsidian.parse.header").normalize_anchor(fragment)
    log.warn("Link target '%s' does not exist in note '%s'", target, location)
  end
  return vim.tbl_map(function(note)
    return note_location(note)
  end, notes)
end

local M = {}

---@param ref obsidian.parse.Ref
---@param callback fun(_:any, locations: lsp.Location[])
---@param source_bufnr? integer Only references read from a buffer have a range to rewrite on creation.
function M.follow_link(ref, callback, source_bufnr)
  local bufnr = source_bufnr or vim.api.nvim_get_current_buf()
  local location, fragment = destination(ref)
  if ref.kind == "footnote" then
    local row = source_bufnr and ref.range.start_row + 1 or vim.api.nvim_win_get_cursor(0)[1]
    return handle_footnote(location, bufnr, row, callback)
  end
  if ref.kind == "markdown" or ref.kind == "autolink" then
    local is_uri, scheme = uri_util.is_uri(location)
    if is_uri then
      return open_uri(location, scheme)
    end
  end
  if location == "" and fragment then
    local note = api.current_note(bufnr, Note._fragment_opts(fragment))
    local section = note and note:resolve_section(fragment)
    if note and section then
      return callback(nil, { note_location(note, section.range) })
    end
    return callback(nil, {})
  end
  if api.is_attachment_path(location) then
    attachment._resolve_async(location, { bufnr = bufnr }, function(path, err)
      if path and not err then
        vim.ui.open(path)
      end
    end)
    return
  end

  local source = vim.api.nvim_buf_get_name(bufnr)
  search.resolve_note_async(location, function(notes)
    if #notes > 0 then
      return callback(nil, note_locations(notes, location, fragment))
    end

    local label = ref.label
    if not label and ref.kind == "wiki" then
      label = link_parser.format(ref.target, ref.anchor, ref.block)
    end
    local block = fragment and vim.startswith(fragment, "#^")
    api.create_new_note(location, function(locations)
      callback(nil, locations or {})
    end, {
      bufnr = bufnr,
      cursor_row = ref.range.start_row + 1,
      range = source_bufnr and { ref.range.start_col + (ref.embed and 2 or 1), ref.range.end_col } or nil,
      label = label,
      anchor = not block and fragment or nil,
      block = block and fragment or nil,
    })
  end, {
    buf_dir = source ~= "" and vim.fs.dirname(source) or nil,
    notes = Note._fragment_opts(fragment),
  })
end

return M
