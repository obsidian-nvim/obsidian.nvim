local vim_uri = require("obsidian.compat").uri
local Range = require "obsidian.range"
local api = require "obsidian.api"
local Workspace = require "obsidian.workspace"
local Note = require "obsidian.note"
local search = require "obsidian.search"

---@param match obsidian.search.BacklinkMatch
---@return lsp.Location
local function backlink_location(match)
  local start_col = match.start or 0
  return {
    uri = vim_uri.from_fname(tostring(match.path)),
    range = {
      start = { line = match.line - 1, character = start_col },
      ["end"] = { line = match.line - 1, character = match["end"] or start_col },
    },
  }
end

---@param bufnr integer
---@param id string
---@return lsp.Location[]
local function footnote_locations(bufnr, id)
  local uri = vim_uri.from_fname(vim.api.nvim_buf_get_name(bufnr))
  return vim.tbl_map(function(ref)
    return {
      uri = uri,
      range = {
        start = { line = ref.lnum - 1, character = ref.start_col },
        ["end"] = { line = ref.lnum - 1, character = ref.end_col },
      },
    }
  end, require("obsidian.footnotes").find_refs(bufnr, id))
end

---@param opts { tag?: boolean, bufnr?: integer, position?: lsp.Position }
---@param callback fun(_:any, locations: lsp.Location[])
return function(opts, callback)
  local bufnr = opts.bufnr or vim.api.nvim_get_current_buf()
  local position = opts.position
  if not position then
    local cursor = vim.api.nvim_win_get_cursor(0)
    position = { line = cursor[1] - 1, character = cursor[2] }
  end
  local source = vim.api.nvim_buf_get_name(bufnr)
  local dir = Workspace.dir(source)
  local ref = api.cursor_ref(bufnr, position)
  if ref and ref.kind == "footnote" then
    return callback(nil, footnote_locations(bufnr, ref.target))
  end

  local function done(matches)
    callback(nil, vim.tbl_map(backlink_location, matches))
  end

  if ref and (ref.kind == "wiki" or ref.kind == "markdown") then
    local query = { anchor = ref.anchor, block = ref.block, dir = dir }
    local function backlinks(note)
      if not note then
        query.refs = { ref.target }
      end
      search.find_backlinks_async(note, done, query)
    end

    -- Only headings need an index for matching nested and standalone anchors.
    -- Block backlinks match the ID directly, including unresolved references.
    local load = { collect_anchor_links = ref.anchor ~= nil }
    if not ref.anchor and not ref.block then
      backlinks(nil)
    elseif ref.target == "" then
      backlinks(Note.from_buffer(bufnr, load))
    else
      search.resolve_note_async(ref.target, function(notes)
        backlinks(#notes == 1 and notes[1] or nil)
      end, { dir = dir, buf_dir = source ~= "" and vim.fs.dirname(source) or nil, notes = load })
    end
    return
  end

  local block = not ref and api.cursor_block(bufnr, position) or nil
  if not ref and not block and opts.tag ~= false then
    local tag = api.cursor_tag(bufnr, position)
    if tag then
      search.find_tags_async(tag, function(locations)
        callback(
          nil,
          vim.tbl_map(function(location)
            return { uri = vim_uri.from_fname(tostring(location.path)), range = Range.to_lsp(location.range, "utf-8") }
          end, locations)
        )
      end, { dir = dir, match = "subtree" })
      return
    end
  end

  local heading = not block and Obsidian.opts.backlinks.parse_headers and api.cursor_heading(bufnr, position.line)
    or nil
  local note = Note.from_buffer(bufnr, { collect_anchor_links = heading ~= nil })
  search.find_backlinks_async(
    note,
    done,
    { anchor = heading and heading.anchor, block = block and block.raw, dir = dir }
  )
end
