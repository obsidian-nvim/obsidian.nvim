local Document = require "obsidian.parse.document"
local Path = require "obsidian.path"
local Range = require "obsidian.range"
local header = require "obsidian.parse.header"
local block_id = require "obsidian.parse.block_id"
local log = require "obsidian.log"
local async = require "obsidian.async"
local fs = require "obsidian.fs"
local source = require "obsidian._source"
local filetypes = require "obsidian.filetypes"
local gitignore = require("obsidian.lib.glob").gitignore
local Workspace = require "obsidian.workspace"
local tags = require "obsidian.tag"

local M = {}

---@class obsidian.search.LinkMatch
---@field link string
---@field line integer
---@field start integer 0-indexed
---@field end integer 0-indexed

---@alias obsidian.LinkMatch obsidian.search.LinkMatch

---@class obsidian.search.BacklinkMatch
---@field path string|obsidian.Path The path to the note where the backlinks were found.
---@field line integer The line number (1-indexed) where the backlink was found.
---@field text string The text of the line where the backlink was found.
---@field start integer|? The start of match (0-indexed)
---@field end integer|? The end of match (0-indexed)
---@field link string actual matched link text

---@alias obsidian.BacklinkMatch obsidian.search.BacklinkMatch

---@class obsidian.search.BacklinkSuggestion
---@field path string Path of the note containing the unlinked mention.
---@field suggestion obsidian.note.LinkSuggestion
---@field candidate obsidian.note.LinkSuggestionCandidate

---@alias obsidian.BacklinkSuggestion obsidian.search.BacklinkSuggestion

---@class obsidian.search.TagLocation
---@field tag string The tag found.
---@field note obsidian.Note The note instance where the tag was found.
---@field path string|obsidian.Path The path to the note where the tag was found.
---@field line integer The line number (1-indexed) where the tag was found.
---@field text string The original source line where the tag was found.
---@field range obsidian.Range The exact source range of the tag.
---@field tag_start integer The 1-based byte column where the tag starts.
---@field tag_end integer The 1-based exclusive byte column where the tag ends.

---@alias obsidian.TagLocation obsidian.search.TagLocation

---@param values string[]
local function iter(values)
  return vim.iter(values)
end

local Opts = require "obsidian.search.opts" -- general class to handle options
local Ripgrep = require "obsidian.search.ripgrep" -- could have other backends in the future...

M.build_grep_cmd = Ripgrep.build_grep_cmd

M._has_ripgrep = function()
  return vim.fn.executable "rg" == 1
end

M.Patterns = {
  -- Tags
  TagCharsRequiredRg = [[[\p{L}\p{N}_/-]*[\p{L}_/-][\p{L}\p{N}_/-]*]],
  TagCharsOptionalRg = [[[\p{L}\p{N}_/-]*]],
}

--- Find inline highlights
---
---@param s string
---
---@return { [1]: integer, [2]: integer }[]
M.find_highlight = function(s)
  local matches = {}
  local search_start = 1
  while search_start < #s do
    local match_start, match_end = s:find("==[^=]+==", search_start)
    if not match_start or not match_end then
      break
    end

    -- Remove highlights that begin/end with whitespace.
    local text = s:sub(match_start + 2, match_end - 2)
    if vim.trim(text) == text then
      matches[#matches + 1] = { match_start, match_end }
    end

    search_start = match_end
  end
  return matches
end

---@class obsidian.search.ripgrep.MatchPath
---
---@field text string

---@class obsidian.search.ripgrep.MatchText
---
---@field text string

---@class obsidian.search.ripgrep.Submatch
---
---@field match obsidian.search.ripgrep.MatchText
---@field start integer
---@field end integer

---@class obsidian.search.ripgrep.MatchData
---
---@field path obsidian.search.ripgrep.MatchPath
---@field lines obsidian.search.ripgrep.MatchText
---@field line_number integer 1-indexed
---@field absolute_offset integer
---@field submatches obsidian.search.ripgrep.Submatch[]

--- Search markdown files in a directory for a given term. Each match is passed to the `on_match` callback.
---
---@param dir string|obsidian.Path?
---@param term string|string[]
---@param opts obsidian.search.RunOpts?
---@param on_match fun(match: obsidian.search.ripgrep.MatchData)
---@param on_exit fun(exit_code: integer)|?
---@return vim.SystemObj handle
M.search_async = function(dir, term, opts, on_match, on_exit)
  local cmd = Ripgrep.build_search_cmd(dir or Workspace.dir(), term, opts)
  return async.run_job_async(cmd, function(line)
    local data = vim.json.decode(line)
    if data["type"] == "match" then
      local match_data = data.data
      on_match(match_data)
    end
  end, function(code)
    if on_exit ~= nil then
      on_exit(code)
    end
  end)
end

--- Find files in a directory matching a given term. Each matching path is
--- passed to the `on_match` callback.
---
---@param dir string|obsidian.Path?
---@param term string?
---@param opts obsidian.search.RunOpts?
---@param on_match fun(path: string)
---@param on_exit fun(exit_code: integer)|?
---@return fun() cancel
M.find_async = function(dir, term, opts, on_match, on_exit)
  local norm_dir = Path.new(dir or Workspace.dir()):resolve { strict = true }
  opts = vim.deepcopy(opts or {})
  local workspace = Obsidian and Workspace.find(norm_dir) or nil

  if workspace then
    local workspace_opts = Workspace.options(workspace)
    local ignore_filters = workspace_opts.file and workspace_opts.file.ignore_filters or {}
    opts.exclude = opts.exclude or {}
    for _, pattern in ipairs(ignore_filters) do
      if not vim.tbl_contains(opts.exclude, pattern) then
        opts.exclude[#opts.exclude + 1] = pattern
      end
    end
  end

  local query = term and string.lower(term) or nil
  local exclude = opts.exclude and gitignore(opts.exclude, { ignoreCase = true }) or nil

  local cancelled = false
  local cancel_backend

  local function finish(paths, code)
    if cancelled then
      return
    end
    for _, path in ipairs(paths) do
      on_match(vim.fs.normalize(path))
    end
    if on_exit ~= nil then
      on_exit(code)
    end
  end

  local function find_with_fs()
    cancel_backend = fs.find_files_async(norm_dir, {
      sort_by = opts.sort_by,
      sort_reversed = opts.sort_reversed,
      ignore = function(path)
        if not exclude then
          return false
        end
        local relative_path = tostring(Path.new(path):relative_to(norm_dir))
        return exclude:check(relative_path)
      end,
      predicate = function(path)
        if not opts.include_non_markdown and filetypes.kind(path) ~= "note" then
          return false
        end
        return not query or string.find(string.lower(vim.fs.basename(path)), query, 1, true) ~= nil
      end,
    }, function(paths)
      finish(paths, 0)
    end)
  end

  if M._has_ripgrep() then
    local handle = vim.system(Ripgrep.build_find_cmd(tostring(norm_dir), opts), { text = true }, function(result)
      vim.schedule(function()
        if cancelled then
          return
        elseif result.code ~= 0 then
          find_with_fs()
          return
        end

        local paths = iter(vim.split(result.stdout or "", "\n", { plain = true, trimempty = true }))
          :filter(function(path)
            if query then
              return string.find(string.lower(vim.fs.basename(path)), query, 1, true) ~= nil
            else
              return true
            end
          end)
          :totable()

        finish(paths, result.code)
      end)
    end)
    cancel_backend = function()
      handle:kill(15)
    end
  else
    find_with_fs()
  end

  return function()
    cancelled = true
    if cancel_backend then
      cancel_backend()
    end
  end
end

---@param term string
---@param dir string|obsidian.Path?
---@param search_opts obsidian.search.Policy?
---@param workspace_opts obsidian.config.Internal
---@param exit_callback fun(paths: string[])
local _search_async = function(term, dir, search_opts, workspace_opts, exit_callback)
  local found = {}
  local result = {}
  local cmds_done = 0

  local function dedup_send(path)
    local key = tostring(path:resolve())
    if not found[key] then
      found[key] = true
      result[#result + 1] = key
    end
  end

  local function on_search_match(content_match)
    local path = Path.new(content_match.path.text)
    dedup_send(path)
  end

  local function on_find_match(path_match)
    local path = Path.new(path_match)
    dedup_send(path)
  end

  local function on_exit()
    cmds_done = cmds_done + 1
    if cmds_done == 2 then
      vim.schedule(function()
        exit_callback(result)
      end)
    end
  end

  M.search_async(
    dir,
    term,
    Opts._prepare(search_opts, { fixed_strings = true, max_count_per_file = 1 }, workspace_opts),
    on_search_match,
    on_exit
  )

  M.find_async(dir, term, Opts._prepare(search_opts, { ignore_case = true }, workspace_opts), on_find_match, on_exit)
end

---@class obsidian.search.FindNotesOpts
---@field _disk_only? boolean Internal: build the disk base of a vault index.
---@field notes? obsidian.note.LoadOpts
---@field search? obsidian.search.Policy
---@field dir? string|obsidian.Path
---@field timeout? integer Synchronous wait in milliseconds.

--- An async version of `find_notes()`.
---
---@param term string The term to search for
---@param callback fun(notes: obsidian.Note[])
---@param opts? obsidian.search.FindNotesOpts
M.find_notes_async = function(term, callback, opts)
  opts = opts or {}
  local dir = opts.dir or Workspace.dir()
  local workspace_opts = Workspace.options(Workspace.find(dir))
  local load_opts = vim.tbl_extend("keep", opts.notes or {}, { max_lines = workspace_opts.search.max_lines })
  local ignore_case = opts.search and opts.search.ignore_case
  local lower = vim.fn.tolower(term)
  local needle = ignore_case and lower or term
  local function matches(draft)
    if vim.fn.tolower(vim.fs.basename(draft.path)):find(lower, 1, true) then
      return true
    end
    for _, line in ipairs(draft.document.lines) do
      if (ignore_case and vim.fn.tolower(line) or line):find(needle, 1, true) then
        return true
      end
    end
    return false
  end

  _search_async(term, dir, opts.search, workspace_opts, function(paths)
    local Note = require "obsidian.note"
    local drafts = not opts._disk_only and source.overlays(dir, opts.search) or {}
    ---@param path string
    ---@return obsidian.Note
    local function read_note(path)
      local draft = drafts[path]
      return draft and draft:note(load_opts) or Note.from_file(path, load_opts)
    end
    local notes = {}
    local err_count = 0
    local first_err, first_err_path
    for _, path in ipairs(source.paths(paths, drafts, matches)) do
      local ok, res = pcall(read_note, path)
      if ok then
        notes[#notes + 1] = res
      else
        err_count = err_count + 1
        if not first_err then
          first_err, first_err_path = tostring(res), path
        end
      end
    end

    -- Report any errors
    if first_err ~= nil and first_err_path ~= nil then
      log.err(
        "%d error(s) occurred during search. First error from note at '%s':\n%s",
        err_count,
        first_err_path,
        first_err
      )
    end

    callback(notes)
  end)
end

--- Find notes matching search term.
---
--- Synchronous wrapper retained for Vim callbacks that must return synchronously
--- (`includeexpr`, command-completion `customlist` functions).
---
---@param term string The term to search for
---@param opts? obsidian.search.FindNotesOpts
---@return obsidian.Note[] notes always returns a list (empty on timeout)
M.find_notes = function(term, opts)
  opts = opts or {}
  local result = async.block_on(function(cb)
    M.find_notes_async(term, cb, opts)
  end, opts.timeout or 1000)
  ---@cast result obsidian.Note[]?
  return result or {}
end

---Find block-reference candidates. Vault searches use a process-local index
---that is built on first use and incrementally refreshed by watched-file events.
---@param term string
---@param callback fun(matches: obsidian.search.BlockSearchMatch[])
---@param opts { dir: string|obsidian.Path?, note_list: obsidian.Note[]?, note_opts: obsidian.note.LoadOpts?, source_path: string?, source_row: integer?, include_unlabeled: boolean? }|?
M.find_blocks_async = function(term, callback, opts)
  callback = vim.schedule_wrap(callback)
  opts = opts or {}
  local block_index = require "obsidian.search.block_index"
  if opts.note_list then
    callback(block_index.from_notes(term, opts.note_list, {
      source_path = opts.source_path,
      source_row = opts.source_row,
      include_unlabeled = opts.include_unlabeled,
    }))
    return
  end

  local dir = opts.dir or Workspace.dir(opts.source_path)
  local dir_string = tostring(dir)
  local workspace = assert(Workspace.find(dir), "block search workspace is missing")
  local workspace_opts = Workspace.options(workspace)
  local note_opts = vim.tbl_extend("force", {}, opts.note_opts or {})
  note_opts.max_lines = note_opts.max_lines or 2147483647
  note_opts.collect_blocks = true
  note_opts.collect_block_candidates = true
  local ignore_filters = workspace_opts.file and workspace_opts.file.ignore_filters or {}
  local version = vim.inspect {
    note_opts = note_opts,
    ignore_filters = ignore_filters,
  }
  local ignore_checker = require("obsidian.ignore")._build_ignore_checker(ignore_filters)
  local Note = require "obsidian.note"

  local source_path = opts.source_path and tostring(vim.fn.resolve(opts.source_path)) or nil
  if source_path then
    local real_source_path = vim.uv.fs_realpath(source_path)
    if type(real_source_path) == "string" then
      source_path = tostring(real_source_path)
    end
    source_path = vim.fs.normalize(source_path --[[@as string]])
  end

  block_index.find(term, callback, {
    dir = dir_string,
    workspace = workspace,
    note_opts = note_opts,
    ignore_checker = ignore_checker,
    version = version,
    source_path = source_path,
    source_row = opts.source_row,
    include_unlabeled = opts.include_unlabeled,
    scan = function(done)
      M.find_notes_async("", function(notes)
        done(notes)
      end, {
        dir = dir,
        _disk_only = true,
        search = { sort = false, include_templates = false, ignore_case = true },
        notes = note_opts,
      })
    end,
    parse_path = function(path)
      local ok, note = pcall(Note.from_file, path, note_opts)
      return ok and note or nil
    end,
  })
end

---@class obsidian.search.ResolveOpts
---@field notes? obsidian.note.LoadOpts
---@field dir? string|obsidian.Path
---@field buf_dir? string|obsidian.Path
---@field timeout? integer Synchronous wait in milliseconds.

---@param query string
---@param callback fun(notes: obsidian.Note[])
---@param opts? obsidian.search.ResolveOpts
M.resolve_note_async = function(query, callback, opts)
  callback = vim.schedule_wrap(callback)
  opts = opts or {}
  local workspace_dir = Path.new(opts.dir or Workspace.dir(opts.buf_dir))
  local workspace_opts = Workspace.options(Workspace.find(opts.buf_dir or workspace_dir))
  local load_opts = vim.tbl_extend("keep", opts.notes or {}, { max_lines = workspace_opts.search.max_lines })

  local Note = require "obsidian.note"

  -- Autocompletion for command args will have this format.
  local note_path, count = string.gsub(query, "^.*  ", "")
  if count > 0 then
    local full_path = workspace_dir / note_path
    callback { Note.get(full_path, load_opts) }
    return
  end

  -- Query might be a path.
  local fname = query
  if filetypes.kind(fname) ~= "note" then
    fname = fname .. ".md"
  end

  local paths_lookup = setmetatable({}, {
    __newindex = function(t, k, v)
      k = k:resolve()
      rawset(t, tostring(k), v) -- avoid duplicate
    end,
  })
  local paths_found = {}

  if opts.buf_dir then
    local sibling = Path.new(opts.buf_dir) / fname
    paths_lookup[sibling] = true
  end

  if workspace_opts.notes_subdir ~= nil then
    local note_in_notes_subdir = workspace_dir / workspace_opts.notes_subdir / fname
    paths_lookup[note_in_notes_subdir] = true
  end

  if workspace_opts.daily_notes.folder ~= nil then
    local notes_in_daily_notes_dir = workspace_dir / workspace_opts.daily_notes.folder / fname
    paths_lookup[notes_in_daily_notes_dir] = true
  end

  -- A relative query is not a path relative to Neovim's working directory.
  local query_path = Path.new(fname)
  if query_path:is_absolute() then
    paths_lookup[query_path] = true
  end
  paths_lookup[workspace_dir / fname] = true

  for path in pairs(paths_lookup) do
    if Path.new(path):is_file() or source.buffer(path) then
      paths_found[#paths_found + 1] = Note.get(path, load_opts)
    end
  end

  if not vim.tbl_isempty(paths_found) then
    return callback(paths_found)
  end

  M.find_notes_async(query, function(results)
    local query_lwr = string.lower(query)

    -- `.base` files only resolve when the query explicitly names them.
    if not vim.endswith(query_lwr, ".base") then
      results = vim.tbl_filter(function(note)
        return not vim.endswith(tostring(note.path), ".base")
      end, results)
    end

    -- We'll gather both exact matches (of ID, filename, and aliases) and fuzzy matches.
    -- If we end up with any exact matches, we'll return those. Otherwise we fall back to fuzzy
    -- matches.
    ---@type obsidian.Note[]
    local exact_matches = {}
    ---@type obsidian.Note[]
    local fuzzy_matches = {}

    for _, note in ipairs(results) do
      ---@cast note obsidian.Note

      local reference_ids = note:reference_ids { lowercase = true }

      -- Check for exact match.
      if vim.list_contains(reference_ids, query_lwr) then
        table.insert(exact_matches, note)
      else
        -- TODO: use vim.fn.fuzzymatch
        -- Fall back to fuzzy match.
        for _, ref_id in ipairs(reference_ids) do
          if string.find(ref_id, query_lwr, 1, true) ~= nil then
            table.insert(fuzzy_matches, note)
            break
          end
        end
      end
    end

    if #exact_matches > 0 then
      callback(exact_matches)
    else
      callback(fuzzy_matches)
    end
  end, { dir = workspace_dir, search = { ignore_case = true }, notes = load_opts })
end

---@param query string
---@param opts? obsidian.search.ResolveOpts
---@return obsidian.Note[]
M.resolve_note = function(query, opts)
  opts = opts or {}
  local result = async.block_on(function(cb)
    M.resolve_note_async(query, cb, opts)
  end, opts.timeout or 1000)
  ---@cast result obsidian.Note[]?
  return result or {}
end

-- Gather all unique links from a note.
--
---@param note obsidian.Note
---@return obsidian.search.LinkMatch[]
M.find_links = function(note)
  local matches = {}
  ---@type table<string, boolean>
  local found = {}
  local path = assert(note.path, "note has no path")
  local document = assert(source.document(path))

  local parse_refs = require "obsidian.parse.refs"
  for row = 0, #document.lines - 1 do
    for _, ref in ipairs(parse_refs.on_row(document, row)) do
      local link = ref.embed and ref.raw:sub(2) or ref.raw
      if not found[link] then
        local match = {
          link = link,
          line = row + 1,
          start = ref.range.start_col + (ref.embed and 1 or 0),
          ["end"] = ref.range.end_col - 1,
        }
        matches[#matches + 1] = match
        found[link] = true
      end
    end
  end

  return matches
end

---@param refs string[]
---@param anchor string|?
---@param block string|?
local function build_backlink_search_term(refs, anchor, block)
  -- Prepare search terms.
  local search_terms = {}

  for _, ref in ipairs(refs) do
    if anchor == nil and block == nil then
      -- Wiki links without anchor/block.
      search_terms[#search_terms + 1] = string.format("[[%s]]", ref)
      search_terms[#search_terms + 1] = string.format("[[%s|", ref)
      -- Markdown link without anchor/block.
      search_terms[#search_terms + 1] = string.format("](%s)", ref)
      -- Markdown link without anchor/block and is relative to root.
      search_terms[#search_terms + 1] = string.format("](/%s)", ref)
      search_terms[#search_terms + 1] = string.format("](./%s)", ref)
      -- Wiki links with anchor/block.
      search_terms[#search_terms + 1] = string.format("[[%s#", ref)
      -- Markdown link with anchor/block.
      search_terms[#search_terms + 1] = string.format("](%s#", ref)
      -- Markdown link with anchor/block and is relative to root.
      search_terms[#search_terms + 1] = string.format("](/%s#", ref)
    elseif anchor ~= nil then
      -- Note: Obsidian allow a lot of different forms of anchor links, so we can't assume
      -- it's the standardized form here.
      -- Wiki links with anchor.
      search_terms[#search_terms + 1] = string.format("[[%s#", ref)
      -- Markdown link with anchor.
      search_terms[#search_terms + 1] = string.format("](%s#", ref)
      -- Markdown link with anchor and is relative to root.
      search_terms[#search_terms + 1] = string.format("](/%s#", ref)
      search_terms[#search_terms + 1] = string.format("](./%s#", ref)
    elseif block ~= nil then
      -- Wiki links with block.
      search_terms[#search_terms + 1] = string.format("[[%s#%s", ref, block)
      -- Markdown link with block.
      search_terms[#search_terms + 1] = string.format("](%s#%s", ref, block)
      -- Markdown link with block and is relative to root.
      search_terms[#search_terms + 1] = string.format("](/%s#%s", ref, block)
      search_terms[#search_terms + 1] = string.format("](./%s#%s", ref, block)
    end
  end

  return search_terms
end

M._build_backlink_search_term = build_backlink_search_term

---@param term string
local function build_in_note_search_term(term)
  local terms = {}

  if vim.startswith(term, "#") then
    term = term:sub(2)
  end

  -- Wiki links with block.
  terms[#terms + 1] = string.format("[[#%s", term)
  -- Markdown link with block.
  terms[#terms + 1] = string.format("](#%s", term)
  -- Markdown link with block and is relative to root.
  terms[#terms + 1] = string.format("](/#%s", term)
  terms[#terms + 1] = string.format("](./#%s", term)

  return terms
end

---@param note obsidian.Note
---@return obsidian.search.BacklinkMatch[]
local function get_in_note_backlink(note, term)
  local matches = {}

  if not term then
    return matches
  end

  local patterns = build_in_note_search_term(term)
  local document = note:parsed_document()

  for lnum, line in ipairs(note.contents or {}) do
    local matched = false
    for _, pat in ipairs(patterns) do
      local start_col = line:find(pat, 1, true)
      while start_col do
        local range = Range.new(lnum - 1, start_col - 1, lnum - 1, start_col - 1 + #pat)
        if not document:intersects(range, Document.INLINE_EXCLUSIONS) then
          matched = true
          break
        end
        start_col = line:find(pat, start_col + #pat, true)
      end
      if matched then
        break
      end
    end
    if matched then
      matches[#matches + 1] = {
        path = tostring(note.path),
        line = lnum,
        start = 0,
        ["end"] = 0,
      }
    end
  end
  return matches
end

---Visit references containing a literal term. rg only selects candidate rows;
---never apply disk offsets to a draft or miss a draft with no disk hits.
---@param dir string|obsidian.Path
---@param terms string[]
---@param visit fun(path: string, ref: obsidian.parse.Ref, line: string)
---@param done fun()
---@return vim.SystemObj
function M.each_ref_async(dir, terms, visit, done)
  local needles = vim.tbl_map(vim.fn.tolower, terms)
  local parse_refs = require "obsidian.parse.refs"

  local function matches(raw)
    local lower = vim.fn.tolower(raw)
    for _, needle in ipairs(needles) do
      if lower:find(needle, 1, true) then
        return true
      end
    end
    return false
  end

  local function collect(path, document, row)
    local line = document.lines[row + 1]
    if line then
      for _, ref in ipairs(parse_refs.on_row(document, row)) do
        if matches(ref.raw) then
          visit(path, ref, line)
        end
      end
    end
  end

  local hits = {}
  local flags = Opts._prepare(nil, { fixed_strings = true, ignore_case = true }, Workspace.options(Workspace.find(dir)))
  return M.search_async(
    dir,
    terms,
    flags,
    function(match)
      local path = vim.fs.normalize(match.path.text)
      hits[path] = hits[path] or {}
      table.insert(hits[path], match.line_number - 1)
    end,
    vim.schedule_wrap(function()
      local drafts = source.overlays(dir)
      for path in pairs(drafts) do
        hits[path] = {}
      end
      local paths = vim.tbl_keys(hits)
      table.sort(paths)
      for _, path in ipairs(paths) do
        local draft = drafts[path]
        if draft then
          for row = 0, #draft.document.lines - 1 do
            collect(path, draft.document, row)
          end
        else
          local lines = fs.read_lines(path)
          if lines then
            local document = Document.parse(lines)
            for _, row in ipairs(hits[path]) do
              collect(path, document, row)
            end
          end
        end
      end
      done()
    end)
  )
end

---@param note obsidian.Note|?
---@param callback fun(matches: obsidian.search.BacklinkMatch[])
---@param opts? obsidian.search.BacklinkOpts
---@return vim.SystemObj handle
M.find_backlinks_async = function(note, callback, opts)
  opts = opts or {}
  local dir = opts.dir or Workspace.dir(note and note.path)
  local block = opts.block and block_id.normalize(opts.block) or nil
  local anchor = opts.anchor and header.normalize_anchor(opts.anchor) or nil
  if note and note.path and (anchor or block) and source.buffer(note.path) then
    note = require("obsidian.note").get(note.path, { collect_anchor_links = anchor ~= nil })
  end
  local anchor_obj = anchor and note and note:resolve_anchor_link(anchor)
  local results = note and get_in_note_backlink(note, block or anchor) or {}
  local refs = note and note:get_reference_paths { urlencode = true } or opts.refs
  assert(refs, "no valid refs for backlinks search")
  local terms = build_backlink_search_term(refs, anchor, block)
  return M.each_ref_async(dir, terms, function(path, ref, line)
    local fragment = ref.block and ("#^" .. ref.block) or (ref.anchor and ("#" .. ref.anchor) or nil)
    if anchor and note and (not fragment or header.normalize_anchor(fragment) ~= anchor) then
      local resolved = fragment and anchor_obj and note:resolve_anchor_link(fragment)
      if not anchor_obj or not resolved or resolved.header ~= anchor_obj.header then
        return
      end
    end
    if block and (not fragment or block_id.normalize(fragment) ~= block) then
      return
    end
    results[#results + 1] = {
      link = ref.embed and ref.raw:sub(2) or ref.raw,
      path = Path.new(path),
      line = ref.range.start_row + 1,
      text = line,
      start = ref.range.start_col + (ref.embed and 1 or 0),
      ["end"] = ref.range.end_col,
    }
  end, function()
    callback(results)
  end)
end

---@param note obsidian.Note
---@param opts? obsidian.search.BacklinkOpts
---@return obsidian.search.BacklinkMatch[] matches always returns a list (empty on timeout)
M.find_backlinks = function(note, opts)
  opts = opts or {}
  local result = async.block_on(function(cb)
    return M.find_backlinks_async(note, cb, opts)
  end, opts.timeout or 1000)
  ---@cast result obsidian.search.BacklinkMatch[]?
  return result or {}
end

---Find unlinked plain-text mentions of other notes inside `note` ("outgoing" suggestions).
---
---@param note obsidian.Note
---@param opts { include_current: boolean?, range: obsidian.Range? }?
---@param callback fun(suggestions: obsidian.note.LinkSuggestion[])
M.find_link_suggestions_async = function(note, opts, callback)
  callback = vim.schedule_wrap(callback)
  callback(require("obsidian.note.link_suggestion").find(note, opts))
end

---Scan a single note file for mentions of `symbols`.
---@param path string
---@param symbols obsidian.note.LinkSuggestionSymbol[]
---@param results obsidian.search.BacklinkSuggestion[]
---@param draft? obsidian._source.Draft
local function scan_note_for_mentions(path, symbols, results, draft)
  local link_suggestion = require "obsidian.note.link_suggestion"

  -- Fast pre-filter: check if any symbol text appears in the raw file before a full parse.
  local raw_content = draft and table.concat(draft.document.lines, "\n") or fs.read_file(path)
  if not raw_content then
    return
  end
  raw_content = raw_content:lower()

  local has_candidate = false
  for _, sym in ipairs(symbols) do
    if raw_content:find(sym.text_lower, 1, true) then
      has_candidate = true
      break
    end
  end
  if not has_candidate then
    return
  end

  local ok_note, other_note = pcall(function()
    return draft and draft:note() or require("obsidian.note").from_file(path)
  end)
  if not ok_note or not other_note then
    return
  end

  local body_first = other_note:parsed_document():body_start_row() + 1
  local source_dir = vim.fs.dirname(vim.fs.normalize(path))
  local code_fence = nil

  local function path_exists(p)
    return vim.uv.fs_stat(p) ~= nil or source.buffer(p) ~= nil
  end

  for row = body_first, #other_note.contents do
    local line = other_note.contents[row]
    ---@cast line string
    local fence = line:match "^%s*(```+)" or line:match "^%s*(~~~+)"
    if fence then
      if not code_fence then
        code_fence = fence
      elseif fence:sub(1, 1) == code_fence:sub(1, 1) and #fence >= #code_fence then
        code_fence = nil
      end
    elseif not code_fence then
      for _, suggestion in ipairs(link_suggestion.find_in_line(line, row, symbols, path_exists, source_dir)) do
        for _, candidate in ipairs(suggestion.candidates) do
          results[#results + 1] = { path = path, suggestion = suggestion, candidate = candidate }
        end
      end
    end
  end
end

---Find unlinked plain-text mentions of `note` (by title or alias) in other notes ("incoming" suggestions).
---Requires the cache to be enabled.
---
---@param note obsidian.Note
---@param opts { dir: string|obsidian.Path? }?
---@param callback fun(suggestions: obsidian.search.BacklinkSuggestion[])
M.find_backlinks_suggestions_async = function(note, opts, callback)
  opts = opts or {}
  callback = vim.schedule_wrap(callback)

  ---@type obsidian.search.BacklinkSuggestion[]
  local results = {}
  local cache = require "obsidian.cache"
  if not note.path or not cache.is_enabled(note.path) then
    return callback(results)
  end

  local current_path = vim.fs.normalize(tostring(note.path))
  local symbols = require("obsidian.note.link_suggestion").symbols_for_path(current_path)
  if #symbols == 0 or not cache.is_ready() then
    return callback(results)
  end

  local dir = opts.dir and vim.fs.normalize(tostring(opts.dir)):gsub("/+$", "") or nil
  local drafts = source.overlays(Workspace.dir(current_path), { include_templates = true })
  for _, path in ipairs(source.paths(vim.tbl_keys(cache.notes.all()), drafts)) do
    local norm_path = vim.fs.normalize(path)
    if norm_path ~= current_path and (not dir or vim.startswith(norm_path, dir .. "/")) then
      scan_note_for_mentions(path, symbols, results, drafts[path])
    end
  end

  callback(results)
end

---@class obsidian.search.FindTagsOpts
---@field search? obsidian.search.Policy
---@field dir? string|obsidian.Path
---@field match? "exact"|"subtree"|"prefix"
---@field timeout? integer Synchronous wait in milliseconds.

--- Find all tags starting with the given search term(s).
---
---@param term string|string[] The search term.
---@param opts? obsidian.search.FindTagsOpts
---@return obsidian.search.TagLocation[] tags always returns a list (empty on timeout)
M.find_tags = function(term, opts)
  opts = opts or {}
  local result = async.block_on(function(cb)
    M.find_tags_async(term, cb, opts)
  end, opts.timeout or 1000)
  ---@cast result obsidian.search.TagLocation[]?
  return result or {}
end

---@param note obsidian.Note
---@param path string|obsidian.Path
---@return obsidian.search.TagLocation[]
local function tag_locations(note, path)
  local locations = {}
  for _, occurrence in
    ipairs(tags.extract(note.raw_contents or note.contents, {
      frontmatter_elements = note.frontmatter_elements,
      document = note:parsed_document(),
    }))
  do
    locations[#locations + 1] = {
      tag = occurrence.tag,
      path = path,
      note = note,
      line = occurrence.range.start_row + 1,
      text = occurrence.text,
      range = occurrence.range,
      tag_start = occurrence.range.start_col + 1,
      tag_end = occurrence.range.end_col,
    }
  end
  return locations
end

---@param path string|obsidian.Path
---@param max_lines integer
---@return obsidian.search.TagLocation[]
local function parse_tag_path(path, max_lines)
  local Note = require "obsidian.note"
  local ok, note = pcall(Note.from_file, path, {
    load_contents = true,
    max_lines = max_lines,
  })
  if not ok then
    return {}
  end
  return tag_locations(note, path)
end

---@param draft obsidian._source.Draft
---@return obsidian.search.TagLocation[]
local function parse_tag_draft(draft)
  local ok, note = pcall(draft.note, draft)
  if not ok then
    return {}
  end
  return tag_locations(note, assert(note.path, "buffer note path is missing"))
end

---Scan the vault for all tag occurrences. Ripgrep only identifies candidate
---files; source-aware parsing decides what is actually a tag.
---@param callback fun(tags: obsidian.search.TagLocation[], err: any?)
---@param opts { search: obsidian.search.Policy?, dir: obsidian.Path|string, config: obsidian.config.Internal }
local function scan_tags_async(callback, opts)
  local path_to_tag_loc = {}
  local processed_paths = {}
  local err_count, first_err, first_err_path = 0, nil, nil

  local function on_match(match_data)
    local path = Path.new(match_data.path.text):resolve { strict = true }
    local path_key = tostring(path)
    if processed_paths[path_key] then
      return
    end
    processed_paths[path_key] = true

    local Note = require "obsidian.note"
    local ok, note = pcall(Note.from_file, path, {
      load_contents = true,
      max_lines = opts.config.search.max_lines,
    })
    if not ok then
      err_count = err_count + 1
      if first_err == nil then
        first_err, first_err_path = note, path
      end
      return
    end
    local locations = tag_locations(note, path)
    if #locations > 0 then
      path_to_tag_loc[path_key] = locations
    end
  end

  M.search_async(
    opts.dir,
    { "#" .. M.Patterns.TagCharsRequiredRg, "^\\s*tags\\s*:" },
    Opts._prepare(opts.search, { ignore_case = true }, opts.config),
    on_match,
    function(code)
      if code ~= 0 and code ~= 1 then
        callback({}, "tag search failed with exit code " .. tostring(code))
        return
      end
      local result = {}
      local paths = vim.tbl_keys(path_to_tag_loc)
      table.sort(paths)
      for _, path in ipairs(paths) do
        vim.list_extend(result, path_to_tag_loc[path])
      end
      if first_err ~= nil and first_err_path ~= nil then
        log.err(
          "%d error(s) occurred during search. First error from note at '%s':\n%s",
          err_count,
          first_err_path,
          first_err
        )
      end
      callback(result)
    end
  )
end

--- An async version of 'find_tags()'.
---@param term string|string[] The search term.
---@param callback fun(tags: obsidian.search.TagLocation[])
---@param opts? obsidian.search.FindTagsOpts
M.find_tags_async = function(term, callback, opts)
  callback = vim.schedule_wrap(callback)
  opts = opts or {}
  local dir = opts.dir or Workspace.dir()
  local dir_string = tostring(dir)
  local workspace = Workspace.find(dir)
  local workspace_opts = Workspace.options(workspace)
  local max_lines = workspace_opts.search.max_lines
  local version = vim.inspect {
    search = opts.search,
    max_lines = max_lines,
    ignore_filters = workspace_opts.file and workspace_opts.file.ignore_filters or {},
  }

  require("obsidian.search.tag_index").find(term, callback, {
    dir = dir_string,
    workspace = workspace,
    workspace_root = workspace and tostring(workspace.root) or dir_string,
    ignore_checker = require("obsidian.ignore")._build_ignore_checker(
      workspace_opts.file and workspace_opts.file.ignore_filters or {}
    ),
    match = opts.match,
    version = version,
    scan = function(done)
      scan_tags_async(done, { search = opts.search, dir = dir, config = workspace_opts })
    end,
    parse_path = function(path)
      return parse_tag_path(path, max_lines)
    end,
    search = opts.search,
    parse_draft = parse_tag_draft,
  })
end

return M
