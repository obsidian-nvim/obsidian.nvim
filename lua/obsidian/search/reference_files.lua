-- The cheap layer of the reference index. A filesystem row represents a path,
-- not a parsed note. Loading attachments never requires reading Markdown.
local cache = require "obsidian.cache"
local cache_note = require "obsidian.cache.note"
local Note = require "obsidian.note"
local filetypes = require "obsidian.filetypes"
local fs = require "obsidian.fs"
local volatile = require "obsidian.cache.volatile"
local Workspace = require "obsidian.workspace"

local M = {}
local serial = 0

-- Read only the fields shared by reference consumers, not tasks or tags.
local function parse(path, lines, with_links)
  if not lines then
    return
  end
  local document = require("obsidian.parse.document").parse(lines)
  local ok, note = pcall(Note.from_lines, lines, path, { document = document, max_lines = #lines })
  if ok then
    return {
      aliases = note.aliases,
      id = note.id,
      properties = note.metadata,
      partial = true,
      links_out = with_links and cache_note.outgoing_links(lines, document) or nil,
    }
  end
end

-- File events replace path tokens. Never retain a parse past the lifetime of
-- its token, or read a whole note just to discover a matching identifier.
local parsed = setmetatable({}, { __mode = "k" })
local identifiers = setmetatable({}, { __mode = "k" })

function M.note_row(files, path, max_lines)
  local token = files.notes[path]
  if not token or files.cached or files.overlays[path] then
    return token
  end
  local rows = max_lines and identifiers or parsed
  local row = parsed[token] or rows[token]
  if not row then
    row = parse(path, fs.read_lines(path, max_lines), not max_lines)
    rows[token] = row
  end
  return row or token
end

-- A cold query reuses filename discovery. Only content matches need rg, and
-- only matching paths need note metadata before the first completion response.
function M.match(files, query, callback)
  local search = require "obsidian.search"
  local opts = Workspace.options(Workspace.find(files.root))
  local term = query:lower()
  local matches = {}
  for path in pairs(files.notes) do
    if files.overlays[path] or vim.fs.basename(path):lower():find(term, 1, true) then
      matches[path] = true
    end
  end
  local function finish()
    local notes = {}
    local paths = vim.tbl_keys(matches)
    local i = 1
    local function step()
      local deadline = vim.uv.hrtime() + 5e6
      while i <= #paths do
        local path = paths[i]
        notes[path] = M.note_row(files, path, opts.search.max_lines)
        i = i + 1
        if vim.uv.hrtime() >= deadline then
          vim.schedule(step)
          return
        end
      end
      callback {
        root = files.root,
        notes = notes,
        attachments = files.attachments,
        cached = false,
        revision = files.revision,
      }
    end
    step()
  end
  if not search._has_ripgrep() then
    finish()
    return
  end
  local flags = require("obsidian.search.opts")._prepare({ sort = false, ignore_case = true }, {
    fixed_strings = true,
    max_count_per_file = 1,
  }, opts)
  search.search_async(files.root, query, flags, function(hit)
    local path = hit.path.text and vim.fs.normalize(hit.path.text)
    if path and files.notes[path] then
      matches[path] = true
    end
  end, vim.schedule_wrap(finish))
end

local function visible(files, path)
  local rel = vim.fs.relpath(files.root, path)
  return rel ~= nil and rel:match "^[^/]+" ~= files.config_dir and not files.ignored(rel)
end

local function change(files, path, row)
  local kind = filetypes.kind(path)
  if kind == "note" then
    files.disk_notes[path] = row
    files.notes[path] = files.overlays[path] or row
  elseif kind == "attachment" then
    files.attachments[path] = row
  else
    return
  end
  files.changed[path] = kind
  files.revision = files.revision + 1
end

-- Only compare snapshots after a store mutation. Unchanged rows retain their
-- identity, so a save doesn't invalidate unrelated groups or formatted links.
local function sync_cache(files, attachments)
  if files.generation == cache.generation() and (not attachments or files.attachments_loaded) then
    return
  end
  local function sync(previous, current)
    for path in pairs(previous) do
      if not current[path] then
        change(files, path, nil)
      end
    end
    for path, row in pairs(current) do
      if previous[path] ~= row and visible(files, path) then
        change(files, path, row)
      end
    end
  end
  if files.generation ~= cache.generation() then
    sync(files.disk_notes, cache.notes.all())
  end
  if attachments or files.attachments_loaded then
    sync(files.attachments, cache.attachments.all())
    files.attachments_loaded = true
  end
  files.generation = cache.generation()
end

local function build(context, done)
  serial = serial + 1
  local files = {
    root = context.root,
    cached = context.cached,
    config_dir = context.config_dir,
    ignored = fs.file_ignore_checker(context.root),
    serial = serial,
    revision = 0,
    disk_notes = {},
    notes = {},
    attachments = {},
    overlays = {},
    changed = {},
  }
  if files.cached then
    done(files)
    return
  end
  return require("obsidian.search").find_async(files.root, nil, {
    include_non_markdown = true,
    sort_by = false,
  }, function(path)
    if filetypes.kind(path) and visible(files, path) then
      change(files, path, {})
    end
  end, function(code)
    if code ~= 0 then
      done(nil, "failed to enumerate reference files")
    else
      done(files)
    end
  end)
end

local function paths(event)
  local deleted = event.type == "deleted" or event.type == vim.lsp.protocol.FileChangeType.Deleted
  return {
    removed = event.old_path or (deleted and event.path),
    changed = event.new_path or (not deleted and event.path),
  }
end

local index = volatile.vault_index {
  version = function(context)
    return context.version
  end,
  build = build,
  matches = function(root, events, context)
    for _, event in ipairs(events) do
      for _, path in pairs(paths(event)) do
        if
          path
          and (vim.fs.basename(path) == ".gitignore" or (not context.cached and filetypes.kind(path)))
          and vim.fs.relpath(root, path)
        then
          return true
        end
      end
    end
    return false
  end,
  update = function(files, events)
    for _, event in ipairs(events) do
      for action, path in pairs(paths(event)) do
        if path and vim.fs.relpath(files.root, path) then
          if vim.fs.basename(path) == ".gitignore" then
            return false
          end
          local stat = action == "changed" and visible(files, path) and vim.uv.fs_stat(path)
          change(files, path, stat and stat.type == "file" and {} or nil)
        end
      end
    end
    return true
  end,
}

function M.did_save(path)
  index:handle { { path = vim.fs.normalize(path), type = "changed" } }
end

local buffers = volatile.buffer_values {}

local function overlay(files)
  local active = {}
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].modified then
      local path = vim.fs.normalize(vim.api.nvim_buf_get_name(buf))
      if filetypes.kind(path) == "note" and visible(files, path) then
        local version = { epoch = path, revision = vim.api.nvim_buf_get_changedtick(buf) }
        local row = buffers:get(buf, "references", version)
        if not row then
          row = parse(path, vim.api.nvim_buf_get_lines(buf, 0, -1, false), true) or {}
          buffers:set(buf, "references", version, row)
        end
        active[path] = row
      end
    end
  end
  local previous = files.overlays
  files.overlays = active
  for path in pairs(previous) do
    if not active[path] then
      change(files, path, files.disk_notes[path])
    end
  end
  for path, row in pairs(active) do
    if previous[path] ~= row then
      change(files, path, files.disk_notes[path])
    end
  end
end

function M.get(root, attachments, callback)
  local opts = Workspace.options(Workspace.find(root))
  local cached = cache.is_ready() and cache.is_enabled(root)
  local config_dir = opts.sync and opts.sync.config_dir or ".obsidian"
  index:get(root, {
    root = root,
    cached = cached,
    config_dir = config_dir,
    version = { cached, config_dir, vim.deepcopy(opts.file.ignore_filters or {}) },
  }, function(files, err)
    if files then
      if files.cached then
        sync_cache(files, attachments)
      end
      overlay(files)
    end
    callback(files, err)
  end)
end

return M
