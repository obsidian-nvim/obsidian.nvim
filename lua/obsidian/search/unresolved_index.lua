local vim_uri = require("obsidian.compat").uri
local Workspace = require "obsidian.workspace"
local filetypes = require "obsidian.filetypes"
local fs_util = require "obsidian.util.fs"
local volatile = require "obsidian.cache.volatile"
local cache_note = require "obsidian.cache.note"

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
  if not fs_util.is_subpath(path, context.root) then
    return false
  end
  local rel = fs_util.relpath(context.root, path)
  local first = rel and rel:match "^[^/]+"
  return first ~= ".git" and first ~= context.config_dir and not (context.ignore and context.ignore:check(rel))
end

local function refresh(value, path, context)
  local kind = filetypes.kind(path)
  if kind and in_scope(path, context) then
    if kind == "note" then
      value.notes[path] = parse(path, require("obsidian.fs").read_lines(path))
    else
      local stat = vim.uv.fs_stat(path)
      value.attachments[path] = (stat and stat.type == "file") or nil
    end
  end
end

local index = volatile.vault_index {
  version = function(context)
    return context.version
  end,
  build = function(context, done)
    local value = { notes = {}, attachments = {} }
    if context.cached then
      local cache = require "obsidian.cache"
      value.notes = cache.notes.all()
      value.attachments = cache.attachments.all()
      done(value)
      return
    end
    return require("obsidian.search").find_async(context.root, nil, { include_non_markdown = true }, function(path)
      refresh(value, path, context)
    end, function(code)
      if code == 0 then
        done(value)
      else
        done(nil, code)
      end
    end)
  end,
  matches = function(root, events, context)
    -- The metadata store has its own watcher and generation counter.
    if not context.cached then
      for _, event in ipairs(events) do
        for _, path in pairs { event.path, event.old_path, event.new_path } do
          if filetypes.kind(path) and fs_util.is_subpath(path, root) then
            return true
          end
        end
      end
    end
    return false
  end,
  update = function(value, events, context)
    for _, event in ipairs(events) do
      local deleted = event.type == "deleted" or event.type == vim.lsp.protocol.FileChangeType.Deleted
      local removed = event.old_path or (deleted and event.path)
      if removed then
        value.notes[removed] = nil
        value.attachments[removed] = nil
      end
      local path = event.new_path or (not deleted and event.path)
      if path then
        refresh(value, path, context)
      end
    end
    value.view = nil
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

local function add_path(lookup, path, root)
  local rel = assert(fs_util.relpath(root, path))
  local basename = vim.fs.basename(path)
  for _, key in ipairs { path, rel, basename, vim.fn.fnamemodify(basename, ":r") } do
    lookup[key:lower()] = true
    lookup[key:lower():gsub("%.md$", "")] = true
  end
end

local function build_lookup(notes, attachments, root)
  local lookup = {}
  for path, row in pairs(notes) do
    add_path(lookup, path, root)
    if row.id then
      lookup[tostring(row.id):lower()] = true
    end
    for _, alias in ipairs(row.aliases or {}) do
      lookup[alias:lower()] = true
    end
  end
  for path in pairs(attachments) do
    add_path(lookup, path, root)
  end

  return lookup
end

---@class obsidian.search.UnresolvedLink
---@field target string Decoded destination, without alias or fragment.
---@field raw_target string
---@field text string Picker display name.
---@field relative_path string? Absolute destination of an explicitly relative link.
---@field attachment boolean
---@field attachment_path string?
---@field references obsidian.api.NoteCreationReference[]

---@return string? key
---@return obsidian.search.UnresolvedLink? entry
local function unresolved_target(raw, source, root, lookup)
  local target = vim_uri.decode(raw):gsub("\\", "/")
  if vim.trim(target) == "" or target:match "^%a[%w+.-]*:" or vim.endswith(target, "/") then
    return
  end
  local relative = vim.startswith(target, "./") or vim.startswith(target, "../")
  local destination = relative and vim.fs.normalize(vim.fs.joinpath(vim.fs.dirname(source), target))
    or target:gsub("^/+", "")
  local key = destination:lower():gsub("%.md$", "")
  if lookup[destination:lower()] or lookup[key] or (relative and not fs_util.is_subpath(destination, root)) then
    return
  end
  local attachment = filetypes.is_attachment(target)
  local attachment_path
  if attachment then
    attachment_path = require("obsidian.link").missing_link_path(raw, source)
    if not attachment_path or not fs_util.is_subpath(attachment_path, root) then
      return
    end
    key = attachment_path:lower()
  end
  return key,
    {
      target = target,
      raw_target = raw,
      text = target:gsub("^%./", ""):gsub("^/+", ""),
      relative_path = relative and destination or nil,
      attachment = attachment,
      attachment_path = attachment_path,
      references = {},
    }
end

local function collect(notes, attachments, root)
  local lookup = build_lookup(notes, attachments, root)
  local entries, by_key = {}, {}
  local paths = vim.tbl_keys(notes)
  table.sort(paths) -- stable representative spelling and reference order
  for _, path in ipairs(paths) do
    for _, ref in ipairs(notes[path].links_out or {}) do
      local key, target = unresolved_target(ref.target or "", path, root, lookup)
      if key and target then
        if not by_key[key] then
          by_key[key] = target
          entries[#entries + 1] = target
        end
        table.insert(
          by_key[key].references,
          { filename = path, lnum = ref.line or 1, col = ref.col or 1, raw = ref.raw or target.target }
        )
      end
    end
  end
  return entries
end

---Get a vault's note/attachment inventory and grouped unresolved references. Overlay
---unsaved aliases and links before resolving: editing one note can resolve links in others.
---@param root string
---@param callback fun(view: { notes: table, attachments: table, unresolved: obsidian.search.UnresolvedLink[] })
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
    ignore = require("obsidian.ignore")._build_ignore_checker(filters),
    version = { cached and cache.generation(), filters, opts.attachments.folder, opts.sync.config_dir },
  }
  index:get(root, context, function(value)
    if not value then
      callback { notes = {}, attachments = {}, unresolved = {} }
      return
    end
    local active = overlays(context)
    if not value.view or not vim.deep_equal(value.overlays, active) then
      local notes = vim.tbl_extend("force", value.notes, active)
      value.view =
        { notes = notes, attachments = value.attachments, unresolved = collect(notes, value.attachments, root) }
      value.overlays = active
    end
    callback(value.view)
  end)
end

return M
