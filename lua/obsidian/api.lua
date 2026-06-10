---builtin functions that are impure, interacts with editor state, like vim.api

local M = {}
local BufferDocument = require "obsidian.document"
local Document = require "obsidian.parse.document"
local Pos = require "obsidian.pos"
local log = require "obsidian.log"
local fs_util = require "obsidian.util.fs"
local header = require "obsidian.parse.header"
local string, table = string, table
local Path = require "obsidian.path"
local config = require "obsidian.config"
local attachment = require "obsidian.attachment"
local Range = require "obsidian.range"
local parse_refs = require "obsidian.parse.refs"
local parse_tags = require "obsidian.parse.tags"
local parse_tasks = require "obsidian.parse.line.tasks"

---@class obsidian.link.FormatLinkOpts : obsidian.link.LinkCreationOpts
---@field path string
---@field dir? string|obsidian.Path Base directory for relative links.

---@alias obsidian.NoteCreationReference obsidian.api.NoteCreationReference
---@class obsidian.api.NoteCreationReference
---@field filename string
---@field lnum integer
---@field col integer
---@field raw string

---@alias obsidian.Selection obsidian.api.Selection
---@class obsidian.api.Selection
---@field lines string[]
---@field selection string
---@field csrow integer
---@field cerow integer
---@field cecol integer
---@field cscol integer

---@alias obsidian.selection obsidian.api.Selection

M.dir = require("obsidian.fs").dir

--- Get the normalized options for a workspace without changing the active workspace.
---@param workspace obsidian.Workspace|?
---@return obsidian.config.Internal
M._workspace_opts = function(workspace)
  workspace = workspace or Obsidian.workspace
  if workspace == Obsidian.workspace then
    return Obsidian.opts
  end

  local overrides = workspace.overrides or {}
  ---@cast overrides obsidian.config
  return config.normalize(overrides, Obsidian._opts)
end

--- Get the templates folder.
---
---@param workspace obsidian.Workspace?
---@return obsidian.Path|?
M.templates_dir = function(workspace)
  local opts = M._workspace_opts(workspace)

  if (not opts.templates.enabled) or opts.templates == nil or opts.templates.folder == nil then
    return nil
  end

  local configured_path = Path.new(opts.templates.folder)
  local paths_to_check
  if configured_path:is_absolute() then
    paths_to_check = { configured_path }
  else
    paths_to_check = { (workspace or Obsidian.workspace).root / configured_path, configured_path }
  end
  for _, path in ipairs(paths_to_check) do
    if path:is_dir() then
      return path
    end
  end

  return nil
end

--- Check if a path represents a note in the workspace.
---
---@param path string|obsidian.Path
---@param workspace obsidian.Workspace|?
---
---@return boolean
M.path_is_note = function(path, workspace)
  path = Path.new(path):resolve()
  workspace = workspace or Obsidian.workspace

  local in_vault = fs_util.is_subpath(path.filename, tostring(workspace.root))
  if not in_vault then
    return false
  end

  -- Check file extension instead of vim.filetype.match to avoid fast event
  -- context issues. vim.filetype.match calls getenv() which is not allowed in
  -- completion context.
  local extension = tostring(path):match "%.([^%.]+)$"
  if not vim.list_contains({ "md", "markdown", "qmd", "base" }, extension) then
    return false
  end

  -- Ignore markdown files in the templates directory.
  local templates_dir = M.templates_dir(workspace)
  if templates_dir ~= nil then
    if templates_dir:is_parent_of(path) then
      return false
    end
  end

  return true
end

---@param path string
---@param style obsidian.link.LinkFormat?
---@param base_dir string|obsidian.Path?
---@return string formatted_path
local function format_path(path, style, base_dir)
  local rel_path = Path.new(path):vault_relative_path()
  if rel_path == nil then
    error "failed to resolve link path relative to vault"
  end

  if style == "absolute" then
    return rel_path
  elseif style == "relative" then
    base_dir = base_dir or Obsidian.buf_dir or M.resolve_workspace_dir()
    if base_dir == nil then
      return rel_path
    end

    local relpath =
      assert(fs_util.relpath(tostring(base_dir), path), "failed to resolve link path against current note")
    return relpath
  else
    return vim.fs.basename(path)
  end
end

---@param opts obsidian.link.FormatLinkOpts
---@return string
M.format_link = function(opts)
  opts.path = format_path(opts.path, opts.format, opts.dir)
  if opts.style == "markdown" then
    return require("obsidian.builtin").markdown_link(opts)
  elseif opts.style == "wiki" or opts.style == nil then
    return require("obsidian.builtin").wiki_link(opts)
  elseif type(opts.style) == "function" then
    return opts.style(opts)
  else
    error(string.format("Invalid link style '%s'", opts.style))
  end
end

---Find the most specific workspace containing a path.
---@param path string|obsidian.Path
---@return obsidian.Workspace|?
M.find_workspace = function(path)
  local normalized = vim.fs.normalize(tostring(Path.new(path):resolve()))
  local match
  for _, ws in ipairs(Obsidian.workspaces or {}) do
    local root = vim.fs.normalize(tostring(ws.root))
    if fs_util.is_subpath(normalized, root) and (not match or #root > #tostring(match.root)) then
      match = ws
    end
  end
  return match
end

---@param path string|obsidian.Path|?
---@return obsidian.Path workspace_root
M.resolve_workspace_dir = function(path)
  local ws
  if path then
    ws = M.find_workspace(path)
  else
    local buf = vim.api.nvim_get_current_buf()
    if vim.b[buf].obsidian_buffer == true then
      ws = M.find_workspace(vim.api.nvim_buf_get_name(buf))
    end
  end
  if ws then
    return ws.root
  elseif Obsidian.workspace then
    return Obsidian.workspace.root
  else
    -- Keep compatibility with callers that provide the legacy state shape.
    return Obsidian.dir
  end
end

--- Get the current note from a buffer.
---
---@param bufnr integer|?
---@param opts obsidian.note.LoadOpts|?
---
---@return obsidian.Note|?
M.current_note = function(bufnr, opts)
  bufnr = bufnr or 0
  local Note = require "obsidian.note"
  local path = vim.api.nvim_buf_get_name(bufnr)
  local workspace = M.find_workspace(path)
  if not workspace or not M.path_is_note(path, workspace) then
    return nil
  end

  return Note.from_buffer(bufnr, opts)
end

---@return [integer, integer, integer, integer] tuple containing { buf, win, row, col }
M.get_active_window_cursor_location = function()
  local buf = vim.api.nvim_win_get_buf(0)
  local win = vim.api.nvim_get_current_win()
  local row, col = unpack(vim.api.nvim_win_get_cursor(win))
  local location = { buf, win, row, col }
  return location
end

---Return the full link under a cursor position.
---@param bufnr integer|?
---@param position lsp.Position|? 0-indexed; defaults to the active window cursor.
---@return string? link
---@return obsidian.parse.RefKind? link_type
---@return [integer, integer]? range
---@return obsidian.parse.Ref?
M.cursor_link = function(bufnr, position)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local row, cur_col
  if position then
    row, cur_col = position.line, position.character
  else
    local cursor = vim.api.nvim_win_get_cursor(0)
    row, cur_col = cursor[1] - 1, cursor[2]
  end
  local line = vim.api.nvim_buf_get_lines(bufnr, row, row + 1, false)[1] or ""
  local document = BufferDocument.get(bufnr)

  for _, ref in ipairs(parse_refs.extract(line, { row = row, lexical = true })) do
    local origin = Range.new(row, ref.range.start_col, row, ref.range.start_col + 1)
    if
      ref.range.start_col <= cur_col
      and cur_col < ref.range.end_col
      and not document:intersects(origin, Document.INLINE_EXCLUSIONS)
      and not document:intersects(ref.range, Document.COMMENTS)
    then
      local link_type = ref.kind
      local link = ref.embed and ref.raw:sub(2) or ref.raw
      local start_col = ref.range.start_col + (ref.embed and 2 or 1)
      return link, link_type, { start_col, ref.range.end_col }, ref
    end
  end
end

---Get the tag under a cursor position, if there is one.
---@param bufnr integer|?
---@param position lsp.Position|?
---@return string?
M.cursor_tag = function(bufnr, position)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local current_line, cur_col, row
  if position then
    row = position.line
    current_line = vim.api.nvim_buf_get_lines(bufnr, row, row + 1, false)[1] or ""
    cur_col = position.character
  else
    local cursor = vim.api.nvim_win_get_cursor(0)
    row = cursor[1] - 1
    current_line = vim.api.nvim_get_current_line()
    cur_col = cursor[2]
  end

  local document = BufferDocument.get(bufnr)
  for _, tag in ipairs(parse_tags.extract(current_line, { row = row, lexical = true })) do
    if
      tag.range.start_col <= cur_col
      and cur_col < tag.range.end_col
      and not document:intersects(tag.range, Document.INLINE_EXCLUSIONS)
    then
      return tag.tag
    end
  end

  local Note = require "obsidian.note"
  local cword = vim.fn.expand "<cWORD>"
  if type(cword) ~= "string" then
    return nil
  end
  local note = Note.from_buffer(bufnr)
  local context = document:context_at(Pos.new(row, cur_col))
  if context.frontmatter and note and vim.list_contains(note.tags, cword) then
    return cword
  end

  return nil
end

--- Get the heading under the cursor, if there is one.
---@return { header: string, level: integer, anchor: string }|?
M.cursor_heading = function()
  local line = vim.api.nvim_get_current_line()
  local first_byte = line:find "%S"
  if first_byte == nil then
    return nil
  end
  local row = vim.api.nvim_win_get_cursor(0)[1] - 1
  local marker = Range.new(row, first_byte - 1, row, first_byte)
  if BufferDocument.get(0):intersects(marker, Document.BODY_EXCLUSIONS) then
    return nil
  end
  return header.parse(line)
end

--- Whether there is a checkbox under the cursor
---@return boolean
M.cursor_checkbox = function()
  local line = vim.api.nvim_get_current_line()
  local task = parse_tasks.extract(line)[1]
  if task == nil then
    return false
  end
  local row = vim.api.nvim_win_get_cursor(0)[1] - 1
  local marker = Range.new(row, task.task_marker_col, row, task.task_marker_col + 3)
  return not BufferDocument.get(0):intersects(marker, Document.BODY_EXCLUSIONS)
end

M.cursor_frontmatter = function()
  local cursor = vim.api.nvim_win_get_cursor(0)
  return BufferDocument.get(0):context_at(Pos.new(cursor[1] - 1, cursor[2])).frontmatter ~= nil
end

------------------
--- buffer api ---
------------------

--- Check if a buffer is empty.
---
---@param bufnr integer|?
---
---@return boolean
M.buffer_is_empty = function(bufnr)
  bufnr = bufnr or 0
  if vim.api.nvim_buf_line_count(bufnr) > 1 then
    return false
  else
    local first_text = vim.api.nvim_buf_get_text(bufnr, 0, 0, 0, 0, {})
    if vim.tbl_isempty(first_text) or first_text[1] == "" then
      return true
    else
      return false
    end
  end
end

--- Open a buffer for the corresponding path.
---
---@param path string|obsidian.Path
---@param opts { line: integer|?, col: integer|?, cmd: string|? }|?
---@return integer bufnr
---@deprecated
M.open_buffer = function(path, opts)
  vim.deprecate("api.open_buffer", "api.open_note", "4.0.0", "obsidian.nvim")
  opts = opts or {}
  return M.open_note({
    filename = tostring(path),
    lnum = opts.line,
    col = opts.col and opts.col + 1,
  }, opts.cmd)
end

local blink_counter = 0

--- Briefly highlight a snapshot range in a matching buffer.
---@param range obsidian.Range
---@param bufnr integer?
---@param opts { timeout: integer?, hl_group: string? }?
M.blink = function(range, bufnr, opts)
  opts = opts or {}
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if Range.is_empty(range) then
    return
  end
  blink_counter = blink_counter + 1
  local ns = vim.api.nvim_create_namespace("obsidian_blink_" .. blink_counter)
  local hl_group = opts.hl_group or "ObsidianBlink"
  vim.api.nvim_set_hl(0, hl_group, { link = "Visual", default = true })

  -- Whole-line ranges can end one row beyond the last physical line.
  local end_row, end_col = range.end_row, range.end_col
  if end_col == 0 and end_row == vim.api.nvim_buf_line_count(bufnr) then
    end_row = end_row - 1
    ---@cast end_row integer
    end_col = #vim.api.nvim_buf_get_lines(bufnr, end_row, end_row + 1, true)[1]
  end
  vim.api.nvim_buf_set_extmark(bufnr, ns, range.start_row, range.start_col, {
    end_row = end_row,
    end_col = end_col,
    hl_group = hl_group,
    hl_mode = "combine",
    priority = 200,
  })
  vim.defer_fn(function()
    if vim.api.nvim_buf_is_valid(bufnr) then
      vim.api.nvim_buf_clear_namespace(bufnr, ns, 0, -1)
    end
  end, opts.timeout or vim.g.obsidian_blink_duration or 500)
end

---@param range obsidian.Range|lsp.Range|?
---@return obsidian.Range|?
local function normalize_range(range)
  if not range then
    return nil
  elseif range.start_row then
    return range
  elseif range.start then
    -- Obsidian's built-in language server uses UTF-8 positions.
    return Range.from_lsp(range, "utf-8")
  end
end

---@param entry obsidian.picker.Entry|vim.quickfix.entry
---@return obsidian.Range|?
local function entry_range(entry)
  local range = rawget(entry, "range")
  if type(range) == "table" then
    return normalize_range(range)
  end

  local lnum = tonumber(entry.lnum)
  local col = tonumber(entry.col) or 1
  local end_lnum = tonumber(entry.end_lnum)
  local end_col = tonumber(entry.end_col)
  if lnum and end_lnum and end_col then
    local start_row = lnum - 1
    local start_col = math.max(col - 1, 0)
    local end_row = end_lnum - 1
    local normalized_end_col = math.max(end_col - 1, 0)
    ---@cast start_row integer
    ---@cast start_col integer
    ---@cast end_row integer
    ---@cast normalized_end_col integer
    return Range.new(start_row, start_col, end_row, normalized_end_col)
  end
end

--- Prompt to create a new note when a link target does not exist.
---
---@param location string Note id or path.
---@param callback (fun(locations: lsp.Location[]|nil)|nil)?
---@param opts { range: [integer, integer]|?, label: string|?, bufnr: integer|?, cursor_row: integer|?, anchor: string|?, block: string|?, references: obsidian.api.NoteCreationReference[]|?, source_path: string|? }|?
M.create_new_note = function(location, callback, opts)
  opts = opts or {}
  local bufnr = opts.bufnr or vim.api.nvim_get_current_buf()
  local cursor_row = opts.cursor_row or vim.api.nvim_win_get_cursor(0)[1]

  local has_template = Obsidian.opts.templates.enabled and Obsidian.opts.templates.folder
  local has_unique = Obsidian.opts.unique_note.enabled

  local options = { "&Yes" }
  if has_template then
    table.insert(options, "Yes with &Template")
  end
  if has_unique then
    table.insert(options, "Yes as &Unique Note")
  end
  table.insert(options, "&No")

  local format_options = table.concat(options, "\n")

  local function update_link(note)
    if opts.range and vim.api.nvim_buf_is_valid(bufnr) then
      local source = vim.api.nvim_buf_get_name(bufnr)
      local new_link = note:format_link {
        label = opts.label or location,
        anchor = opts.anchor,
        block = opts.block,
        dir = source ~= "" and vim.fs.dirname(source) or nil,
      }
      vim.api.nvim_buf_set_text(bufnr, cursor_row - 1, opts.range[1] - 1, cursor_row - 1, opts.range[2], { new_link })
    end
  end

  ---@param note obsidian.Note
  ---@param reference obsidian.api.NoteCreationReference
  ---@return string?
  local function format_reference(note, reference)
    local parsed = parse_refs.extract(reference.raw or "")[1]
    if not parsed or (parsed.kind ~= "wiki" and parsed.kind ~= "markdown") then
      return nil
    end

    -- Relative links must be formatted from the referencing note's directory,
    -- which may not be the current buffer when creation starts from a picker.
    local previous_buf_dir = Obsidian.buf_dir
    local reference_dir = vim.fs.dirname(reference.filename)
    if reference_dir then
      Obsidian.buf_dir = Path.new(reference_dir)
    end
    local ok, new_link = pcall(note.format_link, note, {
      label = parsed.label or location,
      anchor = parsed.anchor,
      block = parsed.block,
      style = parsed.kind,
    })
    Obsidian.buf_dir = previous_buf_dir
    if not ok then
      log.err(new_link)
      return nil
    end

    return (parsed.embed and "!" or "") .. new_link
  end

  ---@param note obsidian.Note
  local function update_references(note)
    local references = vim.deepcopy(opts.references or {})
    table.sort(references, function(a, b)
      if a.filename ~= b.filename then
        return a.filename < b.filename
      elseif a.lnum ~= b.lnum then
        return a.lnum > b.lnum
      else
        return a.col > b.col
      end
    end)

    local buffers = {}
    for _, reference in ipairs(references) do
      local filename = reference.filename
      local lnum = tonumber(reference.lnum)
      local col = tonumber(reference.col)
      local raw = reference.raw
      ---@cast lnum integer
      ---@cast col integer
      if filename and lnum and col and type(raw) == "string" then
        local state = buffers[filename]
        if not state then
          local existing_bufnr = vim.fn.bufnr(filename)
          local was_loaded = existing_bufnr ~= -1 and vim.api.nvim_buf_is_loaded(existing_bufnr)
          state = {
            bufnr = was_loaded and existing_bufnr or nil,
            lines = not was_loaded and vim.fn.readfile(filename) or nil,
            changed = false,
          }
          buffers[filename] = state
        end

        local line
        if state.bufnr then
          line = vim.api.nvim_buf_get_lines(state.bufnr, lnum - 1, lnum, false)[1]
        else
          line = state.lines[lnum]
        end
        local start_col = col - 1
        if line and line:sub(col, col + #raw - 1) == raw then
          local new_link = format_reference(note, reference)
          if new_link then
            if state.bufnr then
              vim.api.nvim_buf_set_text(state.bufnr, lnum - 1, start_col, lnum - 1, start_col + #raw, { new_link })
            else
              state.lines[lnum] = line:sub(1, start_col) .. new_link .. line:sub(col + #raw)
            end
            state.changed = true
          end
        else
          log.warn("Could not update stale reference at %s:%d:%d", filename, lnum, col)
        end
      end
    end

    -- Preserve the usual unsaved-buffer behavior for open notes. Rewrite
    -- unloaded files directly so buffer write hooks do not add unrelated
    -- frontmatter or other generated content.
    for filename, state in pairs(buffers) do
      if state.changed and not state.bufnr then
        vim.fn.writefile(state.lines, filename)
      end
    end
  end

  local function on_created(note)
    update_link(note)
    update_references(note)
    if callback then
      callback { note:_location() }
    end
  end

  local buffer_path = vim.api.nvim_buf_get_name(bufnr)
  local source_path = opts.source_path or (buffer_path ~= "" and buffer_path or nil)
  local action_opts = { source_path = source_path }
  local workspace_dir = M.resolve_workspace_dir(source_path)
  local creation_location = location
  if source_path and (vim.startswith(location, "./") or vim.startswith(location, "../")) then
    local target = vim.fs.normalize(vim.fs.joinpath(vim.fs.dirname(source_path), location))
    if fs_util.is_subpath(target, tostring(workspace_dir)) then
      creation_location = assert(fs_util.relpath(tostring(workspace_dir), target))
      if not creation_location:find("/", 1, true) then
        creation_location = "/" .. creation_location
      end
    end
  end

  local confirm = M.confirm(("Create new note '%s'?"):format(location), format_options)
  if confirm == "Yes" then
    require("obsidian.actions").new(creation_location, on_created, action_opts)
  elseif confirm == "Yes with Template" then
    require("obsidian.actions").new_from_template(creation_location, nil, on_created, action_opts)
  elseif confirm == "Yes as Unique Note" then
    local unique_dir = Obsidian.opts.unique_note.folder and workspace_dir / Obsidian.opts.unique_note.folder
      or workspace_dir
    local note = require("obsidian.unique").new_unique_note(nil, { title = location, dir = unique_dir })
    if note then
      on_created(note)
    end
  else
    return log.warn "Aborted"
  end
end

--- Open a quickfix entry in buffer, with open strategy
---@param entry obsidian.picker.Entry|vim.quickfix.entry|string
---@param cmd string?
---@return integer
M.open_note = function(entry, cmd)
  local path
  if type(entry) == "string" then
    path = entry
  else
    path = entry.filename
  end
  cmd = vim.trim(cmd and cmd or "e")

  ---@type integer|?
  local result_bufnr

  -- Check for buffer in windows and use 'drop' command if one is found.
  for _, winnr in ipairs(vim.api.nvim_list_wins()) do
    local bufnr = vim.api.nvim_win_get_buf(winnr)
    local bufname = vim.api.nvim_buf_get_name(bufnr)
    if bufname == tostring(path) then
      cmd = "drop"
      result_bufnr = bufnr
      break
    end
  end

  vim.cmd(string.format("%s %s", cmd, vim.fn.fnameescape(tostring(path))))
  if type(entry) == "table" and entry.lnum then
    local lnum = tonumber(entry.lnum)
    local col = math.max((tonumber(entry.col) or 1) - 1, 0)
    ---@cast lnum integer
    ---@cast col integer
    vim.api.nvim_win_set_cursor(0, { lnum, col })
  end

  if not result_bufnr then
    result_bufnr = vim.api.nvim_get_current_buf()
  end

  -- Blink the target range, e.g. the full section of an anchor/block link.
  if type(entry) == "table" then
    local range = entry_range(entry)
    if range and not Range.is_empty(range) then
      M.blink(range, result_bufnr)
    end
  end

  return result_bufnr
end

----------------
--- text api ---
----------------

--- Get the current visual selection of text and exit visual mode.
---
---@param opts { strict: boolean|? }|?
---
---@return obsidian.api.Selection|?
M.get_visual_selection = function(opts)
  opts = opts or {}
  -- Adapted from fzf-lua:
  -- https://github.com/ibhagwan/fzf-lua/blob/6ee73fdf2a79bbd74ec56d980262e29993b46f2b/lua/fzf-lua/utils.lua#L434-L466
  -- this will exit visual mode
  -- use 'gv' to reselect the text
  local _, csrow, cscol, cerow, cecol
  local mode = vim.fn.mode()
  if opts.strict and not vim.endswith(string.lower(mode), "v") then
    return
  end

  if mode == "v" or mode == "V" or mode == "" then
    -- if we are in visual mode use the live position
    _, csrow, cscol, _ = unpack(vim.fn.getpos ".")
    _, cerow, cecol, _ = unpack(vim.fn.getpos "v")
    -- exit visual mode
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "n", true)
  else
    -- otherwise, use the last known visual position
    _, csrow, cscol, _ = unpack(vim.fn.getpos "'<")
    _, cerow, cecol, _ = unpack(vim.fn.getpos "'>")
  end

  -- Swap vars if needed
  if cerow < csrow then
    csrow, cerow = cerow, csrow
    cscol, cecol = cecol, cscol
  elseif cerow == csrow and cecol < cscol then
    cscol, cecol = cecol, cscol
  end

  local lines = vim.fn.getline(csrow, cerow)
  assert(type(lines) == "table", "lines is not a table")
  if vim.tbl_isempty(lines) then
    return
  end

  -- When the whole line is selected via visual line mode ("V"), cscol / cecol will be equal to "v:maxcol"
  -- for some odd reason. So change that to what they should be here. See ':h getpos' for more info.
  local maxcol = vim.api.nvim_get_vvar "maxcol"
  if mode == "V" then
    -- visual line doesn't provide columns
    cscol = 1
    cecol = vim.fn.strlen(lines[#lines] or "")
    if cecol < 1 then
      cecol = 1
    end
  else
    if cscol == maxcol then
      cscol = vim.fn.strlen(lines[1] or "")
      if cscol < 1 then
        cscol = 1
      end
    end
    if cecol == maxcol then
      cecol = vim.fn.strlen(lines[#lines] or "")
      if cecol < 1 then
        cecol = 1
      end
    end
  end

  -- Use nvim_buf_get_text which properly handles UTF-8 byte positions.
  -- getpos() returns byte-indexed positions (1-indexed). Visual selection is
  -- inclusive, so cecol points to the first byte of the last selected
  -- character; advance past the full character for the exclusive end.
  local bufnr = vim.api.nvim_get_current_buf()

  local line = vim.api.nvim_buf_get_lines(bufnr, cerow - 1, cerow, false)[1]

  local end_col_for_extraction = cecol
  if line and cecol >= 1 and cecol <= #line then
    end_col_for_extraction = cecol + vim.str_utf_end(line, cecol) + 1
  end

  local selection_lines = vim.api.nvim_buf_get_text(
    bufnr,
    csrow - 1, -- start row (convert to 0-indexed)
    cscol - 1, -- start col in bytes (convert to 0-indexed)
    cerow - 1, -- end row (convert to 0-indexed)
    end_col_for_extraction - 1, -- end col: exclusive, convert to 0-indexed
    {}
  )

  local selection = table.concat(selection_lines, "\n")

  return {
    lines = lines,
    selection = selection,
    csrow = csrow,
    cscol = cscol,
    cerow = cerow,
    cecol = cecol,
  }
end

------------------
--- UI helpers ---
------------------

---Get the strategy for opening notes
---
---@param opt obsidian.config.OpenStrategy
---@return string
M.get_open_strategy = function(opt)
  local OpenStrategy = require("obsidian.types").OpenStrategy

  -- either 'leaf', 'row' for vertically split windows, or 'col' for horizontally split windows
  local cur_layout = vim.fn.winlayout()[1]

  if vim.startswith(OpenStrategy.tab, opt) then
    return "tabedit "
  elseif vim.startswith(OpenStrategy.hsplit, opt) then
    if cur_layout ~= "col" then
      return "split "
    else
      return "e "
    end
  elseif vim.startswith(OpenStrategy.vsplit, opt) then
    if cur_layout ~= "row" then
      return "vsplit "
    else
      return "e "
    end
  elseif vim.startswith(OpenStrategy.vsplit_force, opt) then
    return "vsplit "
  elseif vim.startswith(OpenStrategy.hsplit_force, opt) then
    return "hsplit "
  elseif vim.startswith(OpenStrategy.current, opt) then
    return "e "
  else
    log.err("undefined open strategy '%s'", opt)
    return "e "
  end
end

------------------
--- UI helpers ---
------------------

local INPUT_CANCELLED = "~~~INPUT-CANCELLED~~~"

--- Prompt user for an input. Returns nil if canceled, otherwise a string (possibly empty).
---
---@param prompt string
---@param opts { completion: string|?, default: string|? }|?
---
---@return string|?
M.input = function(prompt, opts)
  opts = opts or {}

  if not vim.endswith(prompt, ": ") then
    prompt = prompt .. ": "
  end

  local input = vim.trim(
    vim.fn.input { prompt = prompt, completion = opts.completion, default = opts.default, cancelreturn = INPUT_CANCELLED }
  )

  if input ~= INPUT_CANCELLED then
    return input
  else
    return nil
  end
end

--- Prompt user for a confirmation.
---@return "Yes"|"No"|string|nil
M.confirm = function(prompt, choices)
  choices = choices or "&Yes\n&No"
  local choices_tbl = vim.split(choices, "\n")
  choices_tbl = vim.tbl_map(function(choice)
    local str = choice:gsub("&", "")
    return str
  end, choices_tbl)

  local choice_idx = vim.fn.confirm(prompt, choices)
  local user_choice = choices_tbl[choice_idx]
  if not user_choice then
    return nil
  end
  return user_choice
end

--- Get the icon associated with a path.
---
---@deprecated use `require("obsidian.icons").get_path_icon` instead.
---@param path string
---@return string icon
M.get_icon = function(path)
  return require("obsidian.icons").get_path_icon(path)
end

---Whether a string is a single bare http(s) URL.
---
---@param text string|?
---@return string|? url the trimmed URL
M.bare_url = function(text)
  if not text then
    return nil
  end
  local trimmed = vim.trim(text)
  return trimmed:match "^https?://%S+$"
end

local paste_ns = vim.api.nvim_create_namespace "obsidian.paste"

---@param line string
---@param col integer 0-indexed byte offset of the cursor character
---@return integer col 0-indexed byte offset just past that character
local function char_end_col(line, col)
  local byte = line:byte(col + 1)
  if not byte then
    return #line
  end
  local len = 1
  if byte >= 240 then -- 11110xxx: 4-byte char
    len = 4
  elseif byte >= 224 then -- 1110xxxx: 3-byte char
    len = 3
  elseif byte >= 192 then -- 110xxxxx: 2-byte char
    len = 2
  end
  return math.min(col + len, #line)
end

---@class obsidian.api.PasteLocation
---@field bufnr integer
---@field extmark integer tracks the insertion point through concurrent edits
---@field cursor [integer, integer] (1,0)-indexed cursor position at record time

---Record where a paste should land, so async results are inserted at the
---position the paste was initiated from, even if the cursor moves (or the
---buffer is edited) while titles and pages are being fetched.
---
---@return obsidian.api.PasteLocation
M.record_paste_location = function()
  local bufnr = vim.api.nvim_get_current_buf()
  local row, col = unpack(vim.api.nvim_win_get_cursor(0))
  local line = vim.api.nvim_buf_get_lines(bufnr, row - 1, row, false)[1] or ""
  -- insert after the cursor character, like `p`
  local insert_col = #line == 0 and 0 or char_end_col(line, col)
  local extmark = vim.api.nvim_buf_set_extmark(bufnr, paste_ns, row - 1, insert_col, {})
  return { bufnr = bufnr, extmark = extmark, cursor = { row, col } }
end

---Discard a recorded paste location without inserting anything.
---
---@param loc obsidian.api.PasteLocation|?
M.discard_paste_location = function(loc)
  if loc and vim.api.nvim_buf_is_valid(loc.bufnr) then
    vim.api.nvim_buf_del_extmark(loc.bufnr, paste_ns, loc.extmark)
  end
end
local discard_location = M.discard_paste_location

---Insert markdown at a recorded paste location: single lines go inline at the
---recorded column, multi-line content is inserted below the recorded line.
---
---@param markdown string
---@param loc obsidian.api.PasteLocation
local function put_markdown(markdown, loc)
  if not vim.api.nvim_buf_is_valid(loc.bufnr) then
    return
  end

  local mark = vim.api.nvim_buf_get_extmark_by_id(loc.bufnr, paste_ns, loc.extmark, {})
  discard_location(loc)
  if not mark or #mark == 0 then
    return
  end
  local row, col = mark[1], mark[2]

  local lines = vim.split(markdown, "\n")
  local end_row, end_col
  if #lines == 1 then
    local ok = pcall(vim.api.nvim_buf_set_text, loc.bufnr, row, col, row, col, lines)
    if not ok then
      return log.warn "Paste target changed before the content was ready"
    end
    end_row, end_col = row, col + #lines[1]
  else
    local ok = pcall(vim.api.nvim_buf_set_lines, loc.bufnr, row + 1, row + 1, false, lines)
    if not ok then
      return log.warn "Paste target changed before the content was ready"
    end
    end_row, end_col = row + #lines, #lines[#lines]
  end

  -- follow the paste, but only if the user hasn't moved away in the meantime
  local win = vim.api.nvim_get_current_win()
  if vim.api.nvim_win_get_buf(win) == loc.bufnr then
    local cur = vim.api.nvim_win_get_cursor(win)
    if cur[1] == loc.cursor[1] and cur[2] == loc.cursor[2] then
      pcall(vim.api.nvim_win_set_cursor, win, { end_row + 1, math.max(end_col - 1, 0) })
    end
  end
end

---Paste a URL in a given form.
---
---@param url string
---@param url_as "link"|"content"|"raw"|? defaults to "link"
---@param opts { backend: obsidian.html.Backend|?, location: obsidian.api.PasteLocation|? }|?
---@return any job
M.paste_url = function(url, url_as, opts)
  opts = opts or {}
  url_as = url_as or "link"
  local loc = opts.location or M.record_paste_location()

  if url_as == "raw" then
    put_markdown(url, loc)
    return
  end

  local weblink = require "obsidian.weblink"

  if url_as == "link" then
    return weblink.title_from_url_async(
      url,
      nil,
      vim.schedule_wrap(function(title)
        put_markdown(weblink.format_markdown_link(url, title), loc)
      end)
    )
  end

  -- url_as == "content": fetch the page and paste its body as markdown
  return weblink.fetch_html_async(url, nil, function(body, err)
    if not body then
      vim.schedule(function()
        discard_location(loc)
      end)
      return log.err("Failed to fetch '%s': %s", url, err)
    end

    weblink.html_to_markdown_async(
      body,
      { mode = "fragment", backend = opts.backend, url = url },
      vim.schedule_wrap(function(markdown, convert_err)
        if not markdown then
          discard_location(loc)
          return log.err("Failed to convert '%s' to markdown: %s", url, convert_err)
        end
        put_markdown(markdown, loc)
      end)
    )
  end)
end

---@class obsidian.api.PasteOpts
---
---What to paste from the clipboard, defaults to "auto":
---html content when available, else a bare URL, else plain text.
---@field kind "auto"|"html"|"url"|"text"|?
---
---How to paste a bare URL, defaults to "link".
---@field url_as "link"|"content"|"raw"|?
---
---HTML conversion backend override, see `Obsidian.opts.html.backend`.
---@field backend obsidian.html.Backend|?
---
---Where to insert the result, defaults to the cursor position at call time.
---@field location obsidian.api.PasteLocation|?

---Smart paste: convert the system clipboard to markdown and insert it at the cursor.
---
---The insertion point is recorded up front, so the cursor is free to move
---while content is converted or fetched.
---
---Non-interactive; see `actions.paste` for the interactive version.
---
---@param opts obsidian.api.PasteOpts|?
---@return any job
M.paste = function(opts)
  opts = opts or {}
  local clipboard = require "obsidian.clipboard"

  local kind = opts.kind or "auto"
  local text = clipboard.get_text()

  if kind == "auto" then
    if clipboard.has_html() then
      kind = "html"
    elseif M.bare_url(text) then
      kind = "url"
    else
      kind = "text"
    end
  end

  if kind == "url" then
    local url = M.bare_url(text)
    if not url then
      return log.warn "No URL in clipboard"
    end
    return M.paste_url(url, opts.url_as, { backend = opts.backend, location = opts.location })
  end

  local loc = opts.location or M.record_paste_location()

  if kind == "html" then
    local content = clipboard.get_html()
    if not content then
      discard_location(loc)
      return log.warn "No HTML content in clipboard"
    end

    return require("obsidian.html").to_markdown_async(
      content,
      { mode = "fragment", backend = opts.backend },
      vim.schedule_wrap(function(markdown, err)
        if not markdown then
          discard_location(loc)
          return log.err("Failed to convert clipboard HTML to markdown: %s", err)
        end
        put_markdown(markdown, loc)
      end)
    )
  else
    if not text then
      discard_location(loc)
      return log.warn "Clipboard is empty"
    end
    put_markdown(text, loc)
  end
end

M.resolve_attachment_path = attachment.resolve_attachment_path
M.resolve_image_path = attachment.resolve_attachment_path
M.is_attachment_path = attachment.is_attachment_path

setmetatable(M, {
  __index = function(_, k)
    return require("obsidian.actions")[k]
  end,
})

return M
