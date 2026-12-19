local vim_uri = require("obsidian.compat").uri
local Workspace = require "obsidian.workspace"
local filetypes = require "obsidian.filetypes"
local fs = require "obsidian.fs"
local fs_util = require "obsidian.util.fs"
local volatile = require "obsidian.cache.volatile"
local cache_note = require "obsidian.cache.note"
local link_parser = require "obsidian.link.parser"

local M = {}

-- Only aliases and outgoing links are needed when the metadata cache isn't ready.
local function parse(path, lines)
  if not lines then
    return
  end
  local document = require("obsidian.parse.document").parse(lines)
  local ok, note = pcall(require("obsidian.note").from_lines, lines, path, { document = document, max_lines = #lines })
  if ok then
    return { aliases = note.aliases, id = note.id, links_out = cache_note.outgoing_links(lines, document) }
  end
end

local function in_scope(path, context)
  local rel = vim.fs.relpath(context.root, path)
  return rel ~= nil and rel:match "^[^/]+" ~= context.config_dir and not context.ignored(rel)
end

local function read_row(path, kind)
  if kind == "note" then
    return parse(path, fs.read_lines(path))
  end
  local stat = vim.uv.fs_stat(path)
  return stat and stat.type == "file" or nil
end

local function lookup_keys(path, row, root)
  local keys = {}
  if not row then
    return keys
  end
  local rel = assert(vim.fs.relpath(root, path))
  local basename = vim.fs.basename(path)
  for _, key in ipairs { path, rel, basename, (basename:gsub("%.[^.]*$", "")) } do
    key = key:lower()
    keys[key] = true
    keys[key:gsub("%.md$", "")] = true
  end
  if type(row) == "table" then
    if row.id then
      keys[tostring(row.id):lower()] = true
    end
    for _, alias in ipairs(row.aliases or {}) do
      keys[alias:lower()] = true
    end
  end
  return keys
end

---@class obsidian.search.UnresolvedReference: obsidian.api.NoteCreationReference
---@field target string Decoded destination as written in this source.

---@class obsidian.search.UnresolvedLink
---@field target string Decoded destination, without alias or fragment.
---@field text string Picker display name.
---@field relative_path string? Absolute destination of an explicitly relative link.
---@field attachment boolean
---@field attachment_path string?
---@field references obsidian.search.UnresolvedReference[]

-- Keep the lookup keys even for resolved links so changes to paths or aliases
-- can identify other sources that need to be checked again.
local function candidate(ref, source, source_dir, root)
  local raw = ref.target or ""
  local target = link_parser.parse(vim_uri.decode(raw))
  target = target:gsub("\\", "/")
  if vim.trim(target) == "" or target:match "^%a[%w+.-]*:" or vim.endswith(target, "/") then
    return
  end
  local relative = vim.startswith(target, "./") or vim.startswith(target, "../")
  local absolute = vim.startswith(target, "/")
  local source_path = not absolute
      and target:find("/", 1, true)
      and vim.fs.normalize(vim.fs.joinpath(source_dir, target))
    or nil
  if relative and (not source_path or not fs_util.is_subpath(source_path, root)) then
    return
  end
  local destination = relative and source_path or target:gsub("^/+", "")
  local key = destination:lower():gsub("%.md$", "")
  local keys = { destination:lower(), key }
  if source_path and not relative then
    keys[#keys + 1] = source_path:lower()
    keys[#keys + 1] = source_path:lower():gsub("%.md$", "")
  end

  local attachment = filetypes.is_attachment(target)
  local attachment_path
  if attachment then
    attachment_path = require("obsidian.link").missing_destination_path(target, source)
    if not attachment_path or not fs_util.is_subpath(attachment_path, root) then
      return
    end
    key = attachment_path:lower()
  end

  return {
    key = key,
    lookup_keys = keys,
    target = target,
    relative_path = relative and destination or nil,
    attachment = attachment,
    attachment_path = attachment_path,
    reference = {
      filename = source,
      lnum = ref.line or 1,
      col = ref.col or 1,
      raw = ref.raw or target,
      target = target,
    },
  }
end

local function new_value(context)
  return {
    root = context.root,
    cached = context.cached,
    ignored = context.ignored,
    disk_notes = {},
    notes = {},
    attachments = {},
    overlays = {},
    dirty_paths = {},
    lookup = {},
    sources = {},
    dependents = {},
    groups = {},
    unresolved = {},
    entry_keys = {},
  }
end

-- Counts keep a key present when several notes share an alias or basename.
local function update_lookup(value, path, before, after, presence)
  local function adjust(keys, delta)
    for key in pairs(keys) do
      local count = value.lookup[key] or 0
      if presence and presence[key] == nil then
        presence[key] = count > 0
      end
      count = count + delta
      value.lookup[key] = count > 0 and count or nil
    end
  end
  adjust(lookup_keys(path, before, value.root), -1)
  adjust(lookup_keys(path, after, value.root), 1)
end

local function set_source(value, path, row)
  local source = value.sources[path] or { missing = {} }
  for key in pairs(source.keys or {}) do
    local dependents = value.dependents[key]
    dependents[path] = nil
    if not next(dependents) then
      value.dependents[key] = nil
    end
  end
  source.keys, source.links = {}, {}
  local source_dir = vim.fs.dirname(path)
  for _, ref in ipairs(row and row.links_out or {}) do
    local link = candidate(ref, path, source_dir, value.root)
    if link then
      source.links[#source.links + 1] = link
      for _, key in ipairs(link.lookup_keys) do
        source.keys[key] = true
        local dependents = value.dependents[key] or {}
        dependents[path] = true
        value.dependents[key] = dependents
      end
    end
  end
  value.sources[path] = source
end

local function resolve_source(value, path, dirty_groups)
  local source = value.sources[path]
  local missing = {}
  for _, link in ipairs(source.links) do
    local resolved = false
    for _, key in ipairs(link.lookup_keys) do
      if value.lookup[key] then
        resolved = true
        break
      end
    end
    if not resolved then
      local links = missing[link.key] or {}
      links[#links + 1] = link
      missing[link.key] = links
    end
  end

  for key in pairs(source.missing) do
    if not missing[key] then
      local group = value.groups[key]
      group.sources[path] = nil
      dirty_groups[key] = true
    end
  end
  for key, links in pairs(missing) do
    if not vim.deep_equal(source.missing[key], links) then
      local group = value.groups[key] or { sources = {} }
      group.sources[path] = links
      value.groups[key] = group
      dirty_groups[key] = true
    end
  end
  source.missing = missing
  if not value.notes[path] then
    value.sources[path] = nil
  end
end

local function refresh_group(value, key)
  local group = value.groups[key]
  local paths = vim.tbl_keys(group.sources)
  local entries = value.unresolved
  if #paths == 0 then
    local slot = group.slot
    if slot then
      local last = #entries
      if slot ~= last then
        entries[slot] = entries[last]
        value.groups[value.entry_keys[last]].slot = slot
        value.entry_keys[slot] = value.entry_keys[last]
      end
      entries[last], value.entry_keys[last] = nil, nil
    end
    value.groups[key] = nil
    return
  end

  table.sort(paths)
  local first = group.sources[paths[1]][1]
  local references = {}
  for _, path in ipairs(paths) do
    for _, link in ipairs(group.sources[path]) do
      references[#references + 1] = link.reference
    end
  end
  local slot = group.slot or (#entries + 1)
  group.slot = slot
  value.entry_keys[slot] = key
  entries[slot] = {
    target = first.target,
    text = first.target:gsub("^%./", ""):gsub("^/+", ""),
    relative_path = first.relative_path,
    attachment = first.attachment,
    attachment_path = first.attachment_path,
    references = references,
  }
end

-- Both parsing and building the initial reference lookup run in short slices.
-- The build publishes a complete view, and cancellation also stops queued slices.
local function build(context, done)
  context.ignored = fs.file_ignore_checker(context.root)
  local value = new_value(context)
  local cancelled, cancel_scan
  local function batches(items, apply, finish)
    -- Cache-backed callers can already have their entire inventory in memory.
    if context.cached then
      for _, item in ipairs(items) do
        apply(item)
      end
      finish()
      return
    end
    local i = 1
    local function step()
      if cancelled then
        return
      end
      local deadline = vim.uv.hrtime() + 5e6
      repeat
        local item = items[i]
        if not item then
          finish()
          return
        end
        apply(item)
        i = i + 1
      until vim.uv.hrtime() >= deadline
      vim.defer_fn(step, 1)
    end
    vim.schedule(step)
  end

  local function build_groups()
    local dirty_groups = {}
    batches(vim.tbl_keys(value.notes), function(path)
      set_source(value, path, value.notes[path])
      resolve_source(value, path, dirty_groups)
    end, function()
      batches(vim.tbl_keys(dirty_groups), function(key)
        refresh_group(value, key)
      end, function()
        done(value)
      end)
    end)
  end

  if context.cached then
    local cache = require "obsidian.cache"
    value.disk_notes = cache.notes.all()
    for path, row in pairs(value.disk_notes) do
      value.notes[path] = row
      update_lookup(value, path, nil, row)
    end
    for path in pairs(cache.attachments.all()) do
      value.attachments[path] = true
      update_lookup(value, path, nil, true)
    end
    build_groups()
    return
  else
    cancel_scan = fs.find_files_async(context.root, {
      sort_by = false,
      predicate = function(path)
        return filetypes.kind(path) ~= nil
      end,
    }, function(paths)
      batches(paths, function(path)
        local kind = filetypes.kind(path)
        if in_scope(path, context) then
          local row = read_row(path, kind)
          if kind == "note" then
            value.disk_notes[path], value.notes[path] = row, row
          else
            value.attachments[path] = row
          end
          update_lookup(value, path, nil, row)
        end
      end, build_groups)
    end)
  end

  return function()
    cancelled = true
    if cancel_scan then
      cancel_scan()
    end
  end
end

local function event_paths(event)
  local deleted = event.type == "deleted" or event.type == vim.lsp.protocol.FileChangeType.Deleted
  return event.old_path or (deleted and event.path) or nil, event.new_path or (not deleted and event.path) or nil
end

local index = volatile.vault_index {
  version = function(context)
    return context.version
  end,
  build = build,
  matches = function(root, events, context)
    -- The metadata store has its own watcher and generation counter.
    if not context.cached then
      for _, event in ipairs(events) do
        for _, path in pairs { event.path, event.old_path, event.new_path } do
          if (filetypes.kind(path) or vim.fs.basename(path) == ".gitignore") and fs_util.is_subpath(path, root) then
            return true
          end
        end
      end
    end
    return false
  end,
  update = function(value, events, context)
    context.ignored = value.ignored
    for _, event in ipairs(events) do
      local removed, changed = event_paths(event)
      for _, path in pairs { removed, changed } do
        if fs_util.is_subpath(path, context.root) then
          if vim.fs.basename(path) == ".gitignore" then
            return false
          end
          local kind = filetypes.kind(path)
          if kind then
            local row = path == changed and in_scope(path, context) and read_row(path, kind) or nil
            if kind == "note" then
              value.disk_notes[path] = row
              value.dirty_paths[path] = "note"
            else
              value.dirty_paths[path] = row or false
            end
          end
        end
      end
    end
    return true
  end,
}

local buffers = volatile.buffer_values {}

local function overlays(context)
  local rows = {}
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].modified then
      local path = vim.fs.normalize(vim.api.nvim_buf_get_name(buf))
      if filetypes.kind(path) == "note" and in_scope(path, context) then
        local version = { epoch = path, revision = vim.api.nvim_buf_get_changedtick(buf) }
        local row = buffers:get(buf, "links", version)
        if not row then
          row = parse(path, vim.api.nvim_buf_get_lines(buf, 0, -1, false)) or {}
          buffers:set(buf, "links", version, row)
        end
        rows[path] = row
      end
    end
  end
  return rows
end

local function apply_changes(value, active)
  local sources, presence, dirty_groups = {}, {}, {}
  for path in pairs(value.overlays) do
    if not active[path] then
      value.dirty_paths[path] = "note"
    end
  end
  for path, row in pairs(active) do
    if value.overlays[path] ~= row then
      value.dirty_paths[path] = "note"
    end
  end
  for path, change in pairs(value.dirty_paths) do
    if change == "note" then
      local before, after = value.notes[path], active[path] or value.disk_notes[path]
      if before ~= after then
        value.notes[path] = after
        if not before or not after or before.id ~= after.id or not vim.deep_equal(before.aliases, after.aliases) then
          update_lookup(value, path, before, after, presence)
        end
        set_source(value, path, after)
        sources[path] = true
      end
    else
      update_lookup(value, path, value.attachments[path], change, presence)
      value.attachments[path] = change or nil
    end
  end
  for key, was_present in pairs(presence) do
    if was_present ~= (value.lookup[key] ~= nil) then
      for path in pairs(value.dependents[key] or {}) do
        sources[path] = true
      end
    end
  end
  for path in pairs(sources) do
    resolve_source(value, path, dirty_groups)
  end
  for key in pairs(dirty_groups) do
    refresh_group(value, key)
  end
  value.overlays = active
  value.dirty_paths = {}
end

---Refresh an uncached disk row as a saved buffer loses its modified overlay.
---@param path string
function M.did_save(path)
  index:handle { { path = vim.fs.normalize(path), type = "changed" } }
end

--- Get a vault's inventory and unresolved references. The view is owned by the
--- index and must be consumed synchronously by the callback.
---@param root string
---@param callback fun(view: { notes: table, attachments: table, unresolved: obsidian.search.UnresolvedLink[], cached: boolean? })
function M.get(root, callback)
  local cache = require "obsidian.cache"
  local workspace = Workspace.find(root)
  local opts = Workspace.options(workspace)
  local cached = cache.is_ready() and root == tostring(Obsidian.dir)
  local filters = opts.file.ignore_filters or {}
  local context = {
    root = root,
    cached = cached,
    config_dir = opts.sync and opts.sync.config_dir or ".obsidian",
    version = { cached and cache.generation(), filters, opts.attachments.folder, opts.sync.config_dir },
  }
  index:get(root, context, function(value)
    if not value then
      callback { notes = {}, attachments = {}, unresolved = {} }
      return
    end
    context.ignored = value.ignored
    apply_changes(value, overlays(context))
    callback(value)
  end)
end

return M
