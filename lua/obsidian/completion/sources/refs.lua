local api = require "obsidian.api"
local completion = require "obsidian.completion.refs"
local docs = require "obsidian.completion.docs"
local util = require "obsidian.util"
local fs_util = require "obsidian.util.fs"
local link_parser = require "obsidian.link.parser"
local header_parser = require "obsidian.parse.header"
local targets = require "obsidian.completion.targets"
local Workspace = require "obsidian.workspace"
local is_note = require("obsidian.filetypes").is_note
local search = require "obsidian.search"
local cache = require "obsidian.cache"

---@class obsidian.completion.sources.refs.Candidate
---@field label string
---@field display_label string
---@field new_text string
---@field documentation table|?
---@field note obsidian.Note|?
---@field anchor obsidian.note.HeaderAnchor|?
---@field link_label? string Original alias used when reformatting ambiguous paths.

---Used to track variables that are used between reusable method calls. This is required, because each
---call to the sources's completion hook won't create a new source object, but will reuse the same one.
---@class obsidian.completion.sources.refs.Context
---@field completion_resolve_callback fun(resp: lsp.CompletionList)
---@field request obsidian.completion.Request
---@field source_dir string Base for relative links from the requesting buffer.
---@field search string|?
---@field insert_start integer|?
---@field insert_end integer|?
---@field anchor_link string|?

local M = {}

---@type lsp.CompletionList
local EMPTY_RESPONSE = {
  isIncomplete = true,
  items = {},
}

---@type integer
local ALL_LINES = 2147483647

---@class obsidian.completion.sources.refs.NewBlockTarget
---@field path string
---@field bufnr integer|?
---@field range lsp.Range
---@field checksum string
---@field placement "inline"|"list-item"|"standalone"
---@field indent string|?

---@class obsidian.completion.sources.refs.BlockItemSpec
---@field note obsidian.Note
---@field block obsidian.note.Block
---@field label string
---@field sort_text string
---@field link string
---@field new_target obsidian.completion.sources.refs.NewBlockTarget|?

---@type table<string, table>
local block_search_pending = {}

--- Returns whether it's possible to complete the search and sets up the search related variables in cc
---@param cc obsidian.completion.sources.refs.Context
---@return boolean success provides a chance to return early if the request didn't meet the requirements
local function can_complete_request(cc)
  local can_complete
  can_complete, cc.search, cc.insert_start, cc.insert_end = completion.can_complete(cc.request)

  if
    not (
      can_complete
      and cc.search ~= nil
      and (
        completion.block_search(cc.search) ~= nil
        or completion.heading_search(cc.search) ~= nil
        or #cc.search >= Obsidian.opts.completion.min_chars
      )
    )
  then
    return false
  end

  return true
end

---@param text string
---@return string
local function block_label(text)
  local label = text:gsub("%s+", " ")
  if vim.fn.strchars(label) > 80 then
    label = vim.fn.strcharpart(label, 0, 79) .. "…"
  end
  return label
end

---@param block obsidian.note.Block
---@return string
local function format_current_block_link(block)
  if Obsidian.opts.link.style == "wiki" then
    return "[[#" .. block.id .. "]]"
  elseif Obsidian.opts.link.style == "markdown" then
    return "[#" .. block.id .. "](#" .. block.id .. ")"
  elseif type(Obsidian.opts.link.style) == "function" then
    return Obsidian.opts.link.style { label = "", path = "", block = block }
  end
  error "not implemented"
end

---Use the headings' original spelling in wiki-link completion while retaining
---nested anchor paths when the selected anchor includes them.
---@param anchor obsidian.note.HeaderAnchor
---@return obsidian.note.HeaderAnchor
local function wiki_completion_anchor(anchor)
  if Obsidian.opts.link.style ~= "wiki" then
    return anchor
  end

  local headers = { anchor.header }
  if anchor.anchor:find("#", 2, true) then
    local parent = anchor.parent
    while parent do
      table.insert(headers, 1, parent.header)
      parent = parent.parent
    end
  end

  -- These characters are parsed as wiki-link syntax rather than heading text.
  -- Keep the normalized anchor when the original spelling cannot be represented safely.
  for _, header in ipairs(headers) do
    if header:find "[|%[%]]" or vim.startswith(header, "^") then
      return anchor
    end
  end

  local formatted = vim.tbl_extend("force", anchor, { anchor = "#" .. table.concat(headers, "#") })
  ---@cast formatted obsidian.note.HeaderAnchor
  return formatted
end

---@param request obsidian.completion.Request
---@param range lsp.Range
---@return string
local function current_completion_text(request, range)
  local suffix_len = range["end"].character - request.character
  return request.cursor_before_line:sub(range.start.character + 1) .. request.cursor_after_line:sub(1, suffix_len)
end

---@param cc obsidian.completion.sources.refs.Context
---@return lsp.Range
---@return string placeholder
---@return string source_path
local function block_completion_request_context(cc)
  local range = {
    start = {
      line = cc.request.line,
      character = assert(cc.insert_start, "block completion insert start is missing"),
    },
    ["end"] = {
      line = cc.request.line,
      character = assert(cc.insert_end, "block completion insert end is missing"),
    },
  }
  local source_name = vim.api.nvim_buf_get_name(cc.request.bufnr)
  local source_path = vim.uv.fs_realpath(vim.fn.resolve(source_name)) or source_name
  source_path = vim.fs.normalize(source_path)
  return range, current_completion_text(cc.request, range), source_path
end

---@param cc obsidian.completion.sources.refs.Context
---@param range lsp.Range
---@param placeholder string
---@param spec obsidian.completion.sources.refs.BlockItemSpec
---@return lsp.CompletionItem
local function make_block_completion_item(cc, range, placeholder, spec)
  ---@type lsp.CompletionItem
  local item = {
    label = spec.label,
    sortText = spec.sort_text,
    filterText = "[[" .. assert(cc.search, "block completion search is missing") .. " " .. spec.label,
    kind = vim.lsp.protocol.CompletionItemKind.Reference,
    textEdit = {
      newText = spec.new_target and placeholder or spec.link,
      range = range,
    },
    data = docs.register { note = spec.note, label = spec.link, block = spec.block },
  }

  local target = spec.new_target
  if target then
    item.command = {
      command = "obsidian.block_reference_new",
      title = "Obsidian create block reference",
      arguments = {
        {
          target_path = target.path,
          target_bufnr = target.bufnr,
          target_range = target.range,
          target_checksum = target.checksum,
          block_id = spec.block.id,
          placement = target.placement,
          indent = target.indent,
          source_bufnr = cc.request.bufnr,
          source_range = range,
          source_text = spec.link,
          placeholder = placeholder,
        },
      },
    }
  end

  return item
end

---@param results obsidian.Note[]
---@param dir string
---@param note_opts obsidian.note.LoadOpts
---@param include_unmatched boolean|?
---@return obsidian.Note[]
local function include_loaded_notes(results, dir, note_opts, include_unmatched)
  local path_to_idx = {}
  for idx, note in ipairs(results) do
    path_to_idx[tostring(note.path)] = idx
  end

  local Note = require "obsidian.note"
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(bufnr) then
      local path = vim.uv.fs_realpath(vim.fn.resolve(vim.api.nvim_buf_get_name(bufnr)))
      path = path and vim.fs.normalize(path)
      if path and fs_util.is_subpath(path, dir) and is_note(path) then
        local idx = path_to_idx[path]
        if not idx or vim.bo[bufnr].modified then
          local note = Note.from_buffer(bufnr, note_opts)
          idx = path_to_idx[tostring(note.path)]
          if idx then
            results[idx] = note
          elseif include_unmatched ~= false then
            results[#results + 1] = note
            path_to_idx[tostring(note.path)] = #results
          end
        end
      end
    end
  end
  return results
end

---@param cc obsidian.completion.sources.refs.Context
---@param scope "current"|"note"|"vault"
---@param matches obsidian.search.BlockSearchMatch[]
local function process_block_search_results(cc, scope, matches)
  local range, placeholder = block_completion_request_context(cc)
  local items = {}
  for _, match in ipairs(matches) do
    local link = scope == "current" and format_current_block_link(match.block)
      or match.note:format_link { label = match.note:display_name(), block = match.block, dir = cc.source_dir }
    local label = block_label(match.text)
    ---@cast label -nil
    if match.existing then
      label = label .. " " .. match.block.id
    end
    if scope == "vault" then
      label = label .. " — " .. match.note:display_name()
    end
    if type(label) ~= "string" then
      error "block label must be a string"
    end

    local new_target
    if not match.existing then
      new_target = {
        path = match.path,
        bufnr = match.bufnr,
        range = {
          start = { line = match.section.range.start_row, character = 0 },
          ["end"] = { line = match.section.range.end_row, character = 0 },
        },
        checksum = match.checksum,
        placement = assert(match.placement, "generated block placement is missing"),
        indent = match.indent,
      }
    end
    items[#items + 1] = make_block_completion_item(cc, range, placeholder, {
      note = match.note,
      block = match.block,
      label = label,
      sort_text = ("%08d:%08d"):format(match.note_index, match.section.range.start_row),
      link = link,
      new_target = new_target,
    })
  end
  cc.completion_resolve_callback { isIncomplete = true, items = items }
end

---@param cc obsidian.completion.sources.refs.Context
---@return string
local function block_request_key(cc)
  return ("%d:%d:%d"):format(
    cc.request.bufnr,
    cc.request.line,
    assert(cc.insert_start, "block completion insert start is missing")
  )
end

---@param cc obsidian.completion.sources.refs.Context
local function cancel_block_request(cc)
  local key = block_request_key(cc)
  local pending = block_search_pending[key]
  if pending then
    block_search_pending[key] = nil
    pending.cc.completion_resolve_callback(EMPTY_RESPONSE)
  end
end

---@param cc obsidian.completion.sources.refs.Context
---@param scope "current"|"note"|"vault"
---@param query string
---@param target string|?
local function process_block_search(cc, scope, query, target)
  local should_complete = vim.fn.strchars(query) >= Obsidian.opts.completion.min_chars
  local note_opts = { max_lines = ALL_LINES, collect_blocks = true, collect_block_candidates = true }
  local _, _, source_path = block_completion_request_context(cc)

  if not should_complete then
    cancel_block_request(cc)
    cc.completion_resolve_callback(EMPTY_RESPONSE)
    if scope == "vault" then
      search.find_blocks_async("", function() end, { source_path = source_path, note_opts = note_opts })
    end
    return
  end

  local key = block_request_key(cc)
  cancel_block_request(cc)
  local request = { cc = cc }
  block_search_pending[key] = request

  local function finish(matches)
    if block_search_pending[key] ~= request then
      return
    end
    block_search_pending[key] = nil
    process_block_search_results(cc, scope, matches)
  end

  local function search_notes(notes)
    if block_search_pending[key] ~= request then
      return
    end
    search.find_blocks_async(query, finish, {
      note_list = notes,
      source_path = source_path,
      source_row = cc.request.line,
    })
  end

  if scope == "current" then
    local note = require("obsidian.note").from_buffer(cc.request.bufnr, {
      collect_blocks = true,
      collect_block_candidates = true,
    })
    search_notes { note }
  elseif scope == "note" then
    search.resolve_note_async(assert(target, "named-note block search requires a target"), search_notes, {
      notes = note_opts,
      buf_dir = source_path and vim.fs.dirname(source_path),
    })
  else
    search.find_blocks_async(query, finish, {
      note_opts = note_opts,
      source_path = source_path,
      source_row = cc.request.line,
    })
  end
end

---@param query string
---@return obsidian.Note[]
local function cached_heading_notes(query)
  local Note = require "obsidian.note"
  ---@type obsidian.Note[]
  local notes = {}
  ---@type table<string, obsidian.Note>
  local path_to_note = {}
  ---@type table<string, table<string, obsidian.note.HeaderAnchor>>
  local path_to_anchors = {}

  for _, heading in ipairs(cache.notes.find_headings(query)) do
    if is_note(heading.path) then
      local note = path_to_note[heading.path]
      local anchors = path_to_anchors[heading.path]
      if not note then
        local row = cache.notes.get(heading.path)
        local created = Note.from_cache(heading.path, row)
        local created_anchors = {}
        rawset(created, "anchor_links", created_anchors)
        path_to_note[heading.path] = created
        path_to_anchors[heading.path] = created_anchors
        notes[#notes + 1] = created
        note = created
        anchors = created_anchors
      end
      anchors[heading.anchor .. ":" .. heading.line] = {
        anchor = heading.anchor,
        header = heading.header,
        level = heading.level,
        line = heading.line,
      }
    end
  end

  return notes
end

---Cached notes whose file name, ID or an alias contains `query`. A query with a
---slash matches the path from the vault root instead of the file name.
---@param query string
---@param dir string
---@return obsidian.Note[]
local function cached_named_notes(query, dir)
  local Note = require "obsidian.note"
  local templates = api.templates_dir(Workspace.find(dir))
  local needle = vim.fn.tolower(query)
  local by_path = query:find("/", 1, true) ~= nil

  ---@param path string
  ---@param row obsidian.cache.NoteRow
  ---@return boolean
  local function matches(path, row)
    local file = by_path and path:sub(#dir + 2) or vim.fs.basename(path)
    local names = { (file:gsub("%.[^.]*$", "")), row.id and tostring(row.id) or nil }
    for _, name in ipairs(vim.list_extend(names, row.aliases or {})) do
      if vim.fn.tolower(name):find(needle, 1, true) then
        return true
      end
    end
    return false
  end

  local notes = {}
  for path, row in pairs(cache.notes.all()) do
    if matches(path, row) and is_note(path) and not (templates and fs_util.is_subpath(path, tostring(templates))) then
      notes[#notes + 1] = Note.from_cache(path, row, { collect_anchor_links = true })
    end
  end
  table.sort(notes, function(a, b)
    return tostring(a.path) < tostring(b.path)
  end)
  return notes
end

---@param note obsidian.Note
---@return obsidian.note.HeaderAnchor[]
local function note_headings(note)
  local headings = {}
  if note.sections then
    for _, section in ipairs(note.sections) do
      if section.header then
        headings[#headings + 1] = {
          anchor = section.anchor,
          header = section.header,
          level = section.level,
          line = section.heading_range.start_row + 1,
          section = section,
        }
      end
    end
  else
    for _, anchor in pairs(note.anchor_links or {}) do
      headings[#headings + 1] = anchor
    end
  end
  return headings
end

---@param cc obsidian.completion.sources.refs.Context
---@param query string
---@param results obsidian.Note[]
local function process_heading_search_results(cc, query, results)
  ---@cast cc.insert_start -nil
  ---@cast cc.insert_end -nil
  ---@cast cc.search -nil
  local range = {
    start = { line = cc.request.line, character = cc.insert_start },
    ["end"] = { line = cc.request.line, character = cc.insert_end },
  }
  local needle = vim.fn.tolower(query)
  local items = {}
  local seen = {}
  local basename_paths = {}

  table.sort(results, function(a, b)
    return tostring(a.path) < tostring(b.path)
  end)

  if Obsidian.opts.link.format == "shortest" then
    for _, note in ipairs(results) do
      local basename = vim.fs.basename(tostring(note.path))
      basename_paths[basename] = basename_paths[basename] or {}
      basename_paths[basename][tostring(note.path)] = true
    end
  end

  for note_idx, note in ipairs(results) do
    local anchors = {}
    for _, anchor in ipairs(note_headings(note)) do
      local key = tostring(note.path) .. ":" .. anchor.line
      local searchable = anchor.header .. " " .. anchor.anchor
      if not seen[key] and (needle == "" or vim.fn.tolower(searchable):find(needle, 1, true)) then
        seen[key] = true
        anchors[#anchors + 1] = anchor
      end
    end
    table.sort(anchors, function(a, b)
      return a.line < b.line
    end)

    for _, anchor in ipairs(anchors) do
      local basename = vim.fs.basename(tostring(note.path))
      local paths = basename_paths[basename]
      local link_format = paths and vim.tbl_count(paths) > 1 and "absolute" or nil
      local link = note:format_link {
        label = note:display_name(),
        anchor = wiki_completion_anchor(anchor),
        dir = cc.source_dir,
        format = link_format,
      }
      local label = anchor.header .. " — " .. note:display_name()
      local item = {
        label = label,
        sortText = ("%08d:%08d"):format(note_idx, anchor.line),
        filterText = "[[##" .. query .. " " .. anchor.header .. " " .. note:display_name(),
        kind = vim.lsp.protocol.CompletionItemKind.Reference,
        textEdit = {
          newText = link,
          range = range,
        },
        data = docs.register { note = note, label = link, anchor = anchor },
      }
      items[#items + 1] = item
    end
  end

  cc.completion_resolve_callback { isIncomplete = true, items = items }
end

---@param cc obsidian.completion.sources.refs.Context
---@param query string
local function process_heading_search(cc, query)
  local source_name = vim.api.nvim_buf_get_name(cc.request.bufnr)
  local dir = Workspace.dir(source_name ~= "" and source_name or nil)
  local note_opts = { max_lines = ALL_LINES, collect_sections = true }
  local function finish(results)
    process_heading_search_results(cc, query, include_loaded_notes(results, dir, note_opts, true))
  end

  if cache.is_enabled(dir) and cache.is_ready() then
    finish(cached_heading_notes(query))
  else
    -- Heading queries also match normalized anchors, which cannot be mapped
    -- reliably back to raw file text (e.g. `http-api` vs `HTTP API`). Enumerate
    -- notes first, then filter their parsed headings below.
    search.find_notes_async("", finish, {
      dir = dir,
      search = { sort = false, include_templates = false, ignore_case = true },
      notes = note_opts,
    })
  end
end

---@param anchor obsidian.note.HeaderAnchor
---@return obsidian.completion.sources.refs.Candidate
local function current_heading(anchor)
  local style = Obsidian.opts.link.style
  local label = "#" .. anchor.header
  local text
  if style == "wiki" then
    text = "[[" .. label .. "]]"
  elseif style == "markdown" then
    text = "[" .. label .. "](" .. anchor.anchor .. ")"
  elseif type(style) == "function" then
    text = style { label = "", path = "", anchor = anchor }
  else
    error "unsupported link style"
  end
  return {
    label = anchor.anchor,
    display_label = label,
    new_text = text,
    documentation = { kind = "markdown", value = string.format("`%s`", text) },
  }
end

---@param cc obsidian.completion.sources.refs.Context
---@param results obsidian.Note[]
local function process_search_results(cc, results, extras)
  if not cc.search then
    return
  end
  ---@cast cc.insert_start -nil
  ---@cast cc.insert_end -nil
  local completion_items = {}
  local link_opts = Workspace.options(Workspace.find(cc.source_dir)).link
  ---@type table<string, obsidian.completion.sources.refs.Candidate>
  local candidates = {}
  local ambiguous = {}

  ---@param candidate obsidian.completion.sources.refs.Candidate
  local function disambiguate(candidate)
    local note = assert(candidate.note, "only named notes can have ambiguous paths")
    candidate.new_text = note:format_link {
      label = candidate.link_label,
      dir = cc.source_dir,
      format = Obsidian.opts.link.format == "relative" and "relative" or "absolute",
      anchor = candidate.anchor,
    }
    candidates[candidate.new_text] = candidate
  end

  for _, note in ipairs(results) do
    local anchors = completion.collect_matching_anchors(note, cc.anchor_link)
    if cc.search == "" and anchors then
      for _, anchor in ipairs(anchors) do
        local candidate = current_heading(anchor)
        candidates[candidate.new_text] = candidate
      end
    else
      ---@param label string
      ---@param alt_label? string
      ---@param anchor? obsidian.note.HeaderAnchor
      local function add(label, alt_label, anchor, dynamic)
        local formatted = anchor and wiki_completion_anchor(anchor)
        local text = (formatted or dynamic)
            and note:format_link { label = label, anchor = formatted, dir = cc.source_dir }
          or targets.format(note, label, cc.source_dir, link_opts)
        local name = alt_label or label
        local display = name
        if anchor and formatted then
          display = display .. (Obsidian.opts.link.style == "wiki" and formatted.anchor or "#" .. anchor.header)
          name = name .. anchor.anchor
        end
        local candidate = {
          label = name,
          link_label = label,
          display_label = display,
          new_text = text,
          note = note,
          anchor = formatted,
        }
        local existing = candidates[text]
        if ambiguous[text] then
          disambiguate(candidate)
        elseif not existing then
          candidates[text] = candidate
        elseif existing.note and tostring(existing.note.path) ~= tostring(note.path) then
          ambiguous[text] = true
          candidates[text] = nil
          disambiguate(existing)
          disambiguate(candidate)
        end
      end

      local function add_alias(label, alt_label, dynamic)
        if anchors then
          for _, anchor in ipairs(anchors) do
            add(label, alt_label, anchor, dynamic)
          end
        else
          add(label, alt_label, nil, dynamic)
        end
      end

      -- Collect all valid aliases for the note, including ID, title, aliases, and filename stem.
      local aliases = { tostring(note.id), note:display_name() }
      if note.path then
        aliases[#aliases + 1] = note.path.stem
      end
      vim.list_extend(aliases, note.aliases)
      vim.list.unique(aliases)

      for _, alias in ipairs(aliases) do
        add_alias(alias)
        local alias_case_matched = util.match_case(cc.search, alias)

        if
          alias_case_matched ~= nil
          and alias_case_matched ~= alias
          and not vim.list_contains(note.aliases, alias_case_matched)
          and Obsidian.opts.completion.match_case
        then
          add_alias(alias_case_matched, nil, true)
        end
      end

      if note.alt_alias ~= nil then
        add_alias(note:display_name(), note.alt_alias)
      end
    end
  end

  for _, option in pairs(candidates) do
    local option_label = option.display_label
    ---@type string
    local label
    if Obsidian.opts.link.style == "wiki" then
      label = string.format("[[%s]]", option_label)
    elseif Obsidian.opts.link.style == "markdown" then
      label = string.format("[%s](…)", option_label)
    elseif type(Obsidian.opts.link.style) == "function" then
      label = Obsidian.opts.link.style { label = option_label, path = "" }
    else
      error "not implemented"
    end

    ---@type lsp.Range
    local textedit_range = {
      ["start"] = {
        line = cc.request.line,
        character = cc.insert_start,
      },
      ["end"] = {
        line = cc.request.line,
        character = cc.insert_end,
      },
    }

    ---@type lsp.CompletionItem
    local item = {
      documentation = option.documentation,
      sortText = option.label,
      filterText = completion.get_filter_text(option.label),
      label = label,
      kind = vim.lsp.protocol.CompletionItemKind.Reference,
      textEdit = {
        newText = option.new_text,
        range = textedit_range,
      },
    }

    if option.note ~= nil then
      item.data = docs.register {
        note = option.note,
        label = option.new_text,
        anchor = option.anchor,
      }
    end

    completion_items[#completion_items + 1] = item
  end

  vim.list_extend(completion_items, extras or {})
  cc.completion_resolve_callback {
    isIncomplete = true,
    items = completion_items,
  }
end

---While the graph warms, keep the existing query-based note search. A ready
---metadata store or fully parsed index can serve the whole fuzzy candidate set.
local function ordinary_references(cc, root)
  local opts = Workspace.options(Workspace.find(root))
  local index = require "obsidian.search.reference_index"
  index.get(root, {
    query = cc.search,
    attachments = true,
    unresolved = "background",
  }, function(view)
    process_search_results(cc, targets.notes(view, root), targets.extras(view, cc, opts))
  end)
end

---@param completion_resolve_callback function
---@param request obsidian.completion.Request
function M.process_completion(completion_resolve_callback, request)
  local source_path = vim.api.nvim_buf_get_name(request.bufnr)
  local cc = {
    completion_resolve_callback = completion_resolve_callback,
    request = request,
    source_dir = source_path ~= "" and vim.fs.dirname(source_path) or Workspace.dir(),
  }

  if not can_complete_request(cc) or not cc.search then
    cc.completion_resolve_callback(EMPTY_RESPONSE)
    return
  end

  local heading_query = completion.heading_search(cc.search)
  if heading_query ~= nil then
    process_heading_search(cc, heading_query)
    return
  end

  local block_scope, block_query, block_target = completion.block_search(cc.search)
  if block_scope and block_query then
    process_block_search(cc, block_scope, block_query, block_target)
    return
  end

  -- All block syntax, including #^id, was routed to process_block_search above.
  if not cc.search:find "[#^|]" then
    ordinary_references(cc, Workspace.dir(source_path ~= "" and source_path or nil))
    return
  end
  local anchor
  cc.search, anchor = link_parser.parse(cc.search)
  cc.anchor_link = anchor and header_parser.normalize_anchor(anchor)

  if cc.search == "" and cc.anchor_link then
    local note = require("obsidian.note").from_buffer(cc.request.bufnr, { collect_anchor_links = true })
    process_search_results(cc, { note })
    return
  end

  local dir = Workspace.dir(source_path)
  if cc.anchor_link and cache.is_enabled(dir) and cache.is_ready() then
    local notes = cached_named_notes(cc.search, dir)
    process_search_results(cc, include_loaded_notes(notes, dir, { collect_anchor_links = true }, false))
  else
    local search_opts = {
      sort = false,
      include_templates = false,
      ignore_case = true,
    }

    search.find_notes_async(cc.search, function(results)
      process_search_results(cc, results)
    end, {
      dir = dir,
      search = search_opts,
      notes = { collect_anchor_links = cc.anchor_link ~= nil },
    })
  end
end

return M
