local vim_uri = require("obsidian.compat").uri
local Workspace = require "obsidian.workspace"
local filetypes = require "obsidian.filetypes"
local fs_util = require "obsidian.util.fs"
local volatile = require "obsidian.cache.volatile"
local link_parser = require "obsidian.link.parser"

local files = require "obsidian.search.reference_files"
local M = { did_save = files.did_save }

---@class obsidian.search.ReferenceView
---@field root string
---@field cached boolean
---@field revision integer
---@field notes table<string, table> Path to metadata, or an empty row until parsed.
---@field attachments table<string, table>
---@field unresolved? obsidian.search.UnresolvedLink[] Absent until the graph is ready.

local function lookup_keys(path, row, root)
  local keys = {}
  if not row then
    return keys
  end
  local rel = assert(vim.fs.relpath(root, path))
  local basename = vim.fs.basename(path)
  for _, key in ipairs { path, rel, basename } do
    key = key:lower()
    keys[key] = true
    keys[key:gsub("%.md$", "")] = true
  end
  -- Only ordinary notes can resolve by stem, ID or alias.
  if filetypes.is_attachment(path) or vim.endswith(path, ".base") then
    return keys
  end
  keys[basename:gsub("%.[^.]*$", ""):lower()] = true
  if row.id then
    keys[tostring(row.id):lower()] = true
  end
  for _, alias in ipairs(row.aliases or {}) do
    keys[alias:lower()] = true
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

local function new_value(inventory)
  return {
    root = inventory.root,
    cached = inventory.cached,
    revision = inventory.revision,
    notes = {},
    attachments = {},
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
  local inventory = context.inventory
  local value = new_value(inventory)
  inventory.changed = {}
  local cancelled
  local function batches(items, apply, finish)
    -- Cache-backed callers can already have their entire inventory in memory.
    if inventory.cached and not context.background then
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

  for path, row in pairs(inventory.attachments) do
    value.attachments[path] = row
    update_lookup(value, path, nil, row)
  end
  batches(vim.tbl_keys(inventory.notes), function(path)
    local row = files.note_row(inventory, path)
    value.notes[path] = row
    update_lookup(value, path, nil, row)
  end, build_groups)

  return function()
    cancelled = true
  end
end

-- The graph has its own waiters. File-only callers never join a graph build.
local index = volatile.vault_index {
  version = function(context)
    return { context.inventory.serial, context.folder }
  end,
  build = build,
}

local function apply_changes(value, inventory)
  local sources, presence, dirty_groups = {}, {}, {}
  for path, kind in pairs(inventory.changed) do
    if kind == "note" then
      local before, after = value.notes[path], files.note_row(inventory, path)
      if before ~= after then
        value.notes[path] = after
        if not before or not after or before.id ~= after.id or not vim.deep_equal(before.aliases, after.aliases) then
          update_lookup(value, path, before, after, presence)
        end
        set_source(value, path, after)
        sources[path] = true
      end
    else
      local row = inventory.attachments[path]
      update_lookup(value, path, value.attachments[path], row, presence)
      value.attachments[path] = row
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
  value.revision = inventory.revision
  inventory.changed = {}
end

---Get a borrowed view, valid for the duration of the callback. `true` waits
---for complete results; `background` returns file candidates while warming.
---@param root string
---@param opts { query?: string, attachments?: boolean, unresolved?: boolean|"background" }
---@param callback fun(view: obsidian.search.ReferenceView)
function M.get(root, opts, callback)
  local attachments = opts.attachments or opts.unresolved == true or opts.unresolved == "background"
  files.get(root, attachments, function(inventory)
    if not inventory then
      callback { root = root, cached = false, revision = 0, notes = {}, attachments = {} }
      return
    end
    local function base_view()
      if opts.query and not inventory.cached then
        files.match(inventory, opts.query, callback)
      else
        callback(inventory)
      end
    end
    if not opts.unresolved then
      base_view()
      return
    end
    local context = {
      inventory = inventory,
      folder = Workspace.options(Workspace.find(root)).attachments.folder,
      background = opts.unresolved == "background",
    }
    local delivered = false
    index:get(root, context, function(value)
      if delivered then
        return
      end
      delivered = true
      if value then
        apply_changes(value, inventory)
        callback(value)
      else
        base_view()
      end
    end)
    if context.background and not delivered then
      delivered = true
      base_view()
    end
  end)
end

return M
