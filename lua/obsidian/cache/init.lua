--- Obsidian cache: ORM-style repository over swappable backend.
---
--- v2 stores typed note and attachment rows behind separate repositories.
--- Wired to LSP document-save and watched-file events for live updates.

local vim_uri = require("obsidian.compat").uri
local log = require "obsidian.log"
local watchfiles = require "obsidian.lsp.watchfiles"
local cache_note = require "obsidian.cache.note"
local async = require "obsidian.async"
local fs = require "obsidian.fs"
local progress = require "obsidian.progress"
local filetypes = require "obsidian.filetypes"
local ignore = require "obsidian.ignore"
local Path = require "obsidian.path"

local M = {}
local Workspace = require "obsidian.workspace"
local fs_util = require "obsidian.util.fs"

---@class obsidian.cache.Backend
---@field open fun(opts: table): obsidian.cache.Store

---@class obsidian.cache.Store
---@field close fun(self: obsidian.cache.Store)?
---@field flush fun(self: obsidian.cache.Store)?
---@field get fun(self: obsidian.cache.Store, key: string): table?
---@field all fun(self: obsidian.cache.Store): table<string, table>
---@field put fun(self: obsidian.cache.Store, key: string, row: table)
---@field delete fun(self: obsidian.cache.Store, key: string)

---@class obsidian.cache.FileStat
---@field size integer
---@field mtime_sec integer
---@field mtime_nsec integer

---@class obsidian.cache.NoteRow
---@field kind "note"
---@field stat obsidian.cache.FileStat
---@field aliases? string[]
---@field tags? string[]
---@field properties? table<string, any>
---@field links_out? table[]
---@field tasks? table[]

---@class obsidian.cache.AttachmentRow
---@field kind "attachment"
---@field stat obsidian.cache.FileStat
---@field extension string

---@alias obsidian.cache.Row obsidian.cache.NoteRow|obsidian.cache.AttachmentRow

---@class obsidian.cache.HeadingRow
---@field path string
---@field header string
---@field anchor string
---@field level integer
---@field line integer 1-based

---@type table<string, any>
local backends = {
  json = require "obsidian.cache.json_backend",
  memory = require "obsidian.cache.memory_backend",
}

---@class obsidian.cache.Scan
---@field touched table<string, boolean> Live writes that take precedence over the scan.
---@field cancel fun()

---@class obsidian.cache.State
---@field scan? obsidian.cache.Scan
---@field backend obsidian.cache.Store
---@field vault string
---@field flush_timer uv.uv_timer_t|nil
---@field unregister fun()|nil
---@field ready boolean
---@field pending fun()[]

---@type obsidian.cache.State?
local state = nil
local generation = 0

local FLUSH_DEBOUNCE_MS = 2000

-- HACK: remove after string refactor
---@param path string|obsidian.Path
---@return string
local function canonical_path(path)
  return tostring(Path.new(path):resolve())
end

---@param abs_path string
---@param kind "note"|"attachment"
---@return obsidian.cache.Row?
local function build_row(abs_path, kind)
  if not state then
    return nil
  end

  if kind == "note" then
    return cache_note.build(abs_path)
  end

  local stat = vim.uv.fs_stat(abs_path)
  if not stat or stat.type ~= "file" then
    return nil
  end
  return {
    kind = "attachment",
    stat = {
      mtime_sec = stat.mtime.sec,
      mtime_nsec = stat.mtime.nsec,
      size = stat.size,
    },
    extension = filetypes.extension(abs_path),
  }
end

---@param abs_path string
---@return boolean
local function is_in_vault(abs_path)
  if not state then
    return false
  end
  return fs_util.is_subpath(abs_path, state.vault)
end

---@param abs_path string
---@return boolean
local function is_internal(abs_path)
  if not state then
    return true
  end
  local rel = vim.fs.relpath(state.vault, abs_path) or abs_path
  local first = rel:match "^([^/\\]+)"
  local opts = Obsidian.opts or {}
  local config_dir = opts.sync and opts.sync.config_dir or ".obsidian"
  return first == config_dir or first == ".git"
end

---@param current obsidian.cache.State
local function stop_flush_timer(current)
  if current.flush_timer then
    current.flush_timer:stop()
    current.flush_timer:close()
    current.flush_timer = nil
  end
end

---@param path? string Path written outside a full scan.
local function record_change(path)
  if not state then
    return
  end
  if path and state.scan then
    state.scan.touched[path] = true
  end
  generation = generation + 1
  if not state.backend.flush then
    return
  end
  stop_flush_timer(state)
  local timer
  timer = vim.defer_fn(function()
    if not state or state.flush_timer ~= timer then
      return
    end
    state.flush_timer = nil
    if state.backend then
      local ok, err = pcall(function()
        state.backend:flush()
      end)
      if not ok then
        log.err("[cache] flush failed: %s", err)
      end
    end
  end, FLUSH_DEBOUNCE_MS)
  state.flush_timer = timer
end

---@param abs_path string
---@return boolean
local function is_ignored(abs_path)
  if not state then
    return true
  end
  -- TODO: if users need cache-specific ignore behavior, add an option to override
  -- this. For now cache follows the global file.ignore_filters path.
  return ignore.is_ignored(assert(vim.fs.relpath(state.vault, abs_path)))
end

---@param abs_path string
local function reindex_one(abs_path)
  if not state then
    return
  end
  abs_path = canonical_path(abs_path)
  if not is_in_vault(abs_path) then
    return
  end
  local kind = filetypes.kind(abs_path)
  if not kind or is_internal(abs_path) or is_ignored(abs_path) then
    state.backend:delete(abs_path)
    record_change(abs_path)
    return
  end
  local row = build_row(abs_path, kind)
  if row then
    state.backend:put(abs_path, row)
  else
    -- A missing or malformed file must not leave structured data from an older
    -- version of the file visible through the cache.
    state.backend:delete(abs_path)
  end
  record_change(abs_path)
end

---@param abs_path string
local function remove_one(abs_path)
  abs_path = canonical_path(abs_path)
  if not state or not is_in_vault(abs_path) then
    return
  end
  state.backend:delete(abs_path)
  record_change(abs_path)
end

---@param old_path string
---@param new_path string
local function rename_one(old_path, new_path)
  remove_one(old_path)
  reindex_one(new_path)
end

---@param ev table
---@return string?
local function event_path(ev)
  if ev.path then
    return canonical_path(ev.path)
  elseif ev.uri then
    return canonical_path(vim_uri.to_fname(ev.uri))
  end
end

---@param events table[]
local function on_events(events)
  local FileChangeType = vim.lsp.protocol.FileChangeType
  for _, ev in ipairs(events) do
    local path = event_path(ev)
    if
      ev.type == "created"
      or ev.type == "changed"
      or ev.type == FileChangeType.Created
      or ev.type == FileChangeType.Changed
    then
      if path then
        reindex_one(path)
      end
    elseif ev.type == "deleted" or ev.type == FileChangeType.Deleted then
      if path then
        remove_one(path)
      end
    elseif ev.type == "renamed" then
      rename_one(ev.old_path, ev.new_path)
    end
  end
end

---@param row obsidian.cache.Row
---@param stat uv.fs_stat.result
---@return boolean
local function stat_matches(row, stat)
  local cached = row.stat
  return cached ~= nil
    and cached.mtime_sec == stat.mtime.sec
    and cached.mtime_nsec == stat.mtime.nsec
    and cached.size == stat.size
end

---@param row obsidian.cache.Row?
---@param path string
---@param stat uv.fs_stat.result
---@return boolean
local function entry_matches(row, path, stat)
  local kind = filetypes.kind(path)
  if type(row) ~= "table" or not kind or row.kind ~= kind or not stat_matches(row, stat) then
    return false
  end
  return kind ~= "attachment" or row.extension == filetypes.extension(path)
end

---The cache includes hidden and gitignored files, unlike note searches.
---@return obsidian.fs.FindAsyncOpts
local function scan_opts()
  return {
    hidden = true,
    gitignore = false,
    ignore = false,
    sort_by = false,
    prune = is_internal,
    predicate = function(path)
      return filetypes.kind(path) ~= nil and not is_internal(path) and not is_ignored(path)
    end,
  }
end

---Stage changes so readers and the flush timer see the last complete index
---between batches. A live save or watcher event always wins over staged data.
---@param current obsidian.cache.State
---@param force boolean
local function new_index(current, force)
  local backend = current.backend
  local found = {}
  local excluded_from_check = fs.file_ignore_checker(current.vault, fs.note_walk_opts(current.vault))
  local notes, attachments, excluded, skipped = 0, 0, 0, 0
  ---@type table<string, table|false>
  local changes = {}

  ---@param path string
  local function inspect(path)
    -- Count the same candidates as :Obsidian check, even if parsing fails.
    -- Keep the broader set of metadata available to cache consumers.
    local kind = filetypes.kind(path)
    if kind == "attachment" then
      attachments = attachments + 1
    elseif excluded_from_check(assert(vim.fs.relpath(current.vault, path))) then
      excluded = excluded + 1
    else
      notes = notes + 1
    end

    path = canonical_path(path)
    local stat = vim.uv.fs_stat(path)
    if not kind or not stat or stat.type ~= "file" then
      skipped = skipped + 1
      return
    end
    found[path] = true
    if force or not entry_matches(backend:get(path), path, stat) then
      changes[path] = build_row(path, kind) or false
      if not changes[path] then
        skipped = skipped + 1
      end
    end
  end

  ---@param total integer
  local function summary(total)
    local function label(n, noun)
      return ("%d %s%s"):format(n, noun, n == 1 and "" or "s")
    end
    local parts = { label(notes, "note"), label(attachments, "attachment") }
    if excluded > 0 then
      parts[#parts + 1] = ("%d excluded from check"):format(excluded)
    end
    local message = ("%s scanned (%s)"):format(label(total, "file"), table.concat(parts, ", "))
    return skipped > 0 and ("%s; %d skipped"):format(message, skipped) or message
  end

  ---@param path string
  local function check_stale(path)
    if not found[path] and not found[canonical_path(path)] then
      changes[path] = false
    end
  end

  -- Publish without yielding. Schedule one flush, not one timer per file.
  local function publish()
    local scan = current.scan
    for path, row in pairs(changes) do
      if not scan or not scan.touched[path] then
        if row then
          backend:put(path, row)
        else
          backend:delete(path)
        end
      end
    end
    if next(changes) then
      record_change()
    end
  end

  return { inspect = inspect, check_stale = check_stale, publish = publish, summary = summary }
end

local function mark_ready()
  if not state then
    return
  end
  local ready_state = state
  state.ready = true
  local pending = state.pending
  state.pending = {}
  for _, fn in ipairs(pending) do
    if state ~= ready_state then
      break -- A callback switched workspaces. Don't deliver the new store to old requests.
    end
    local ok, err = pcall(fn)
    if not ok then
      log.err("[cache] pending callback failed: %s", err)
    end
  end
end

---@param current obsidian.cache.State
---@param force boolean
---@param on_done? fun(summary: string)
local function start_scan(current, force, on_done)
  if current.scan then
    current.scan.cancel()
  end
  local cancel_discovery
  local function stop()
    current.scan = nil
    if cancel_discovery then
      cancel_discovery()
    end
  end
  local task = progress.start(force and "Rebuilding cache" or "Indexing vault", "Scanning files", {
    delay_ms = not force and 200 or nil,
    on_cancel = function()
      stop()
      if state == current and not current.ready then
        M.shutdown() -- Never expose unvalidated persisted rows.
      end
    end,
  })
  local scan = {
    touched = {},
    cancel = function()
      stop()
      task:finish("cancel", "Cancelled")
    end,
  }
  current.scan = scan

  async.run(function()
    local files, err = async.await(1, function(done)
      local opts = scan_opts()
      opts.on_error = function(reason)
        done(nil, reason)
      end
      cancel_discovery = fs.find_files_async(current.vault, opts, done)
    end)
    assert(files, err)
    cancel_discovery = nil
    local index = new_index(current, force)
    task:each(files, "files", index.inspect)
    if current.scan ~= scan then
      return
    end
    task:each(vim.tbl_keys(current.backend:all()), nil, index.check_stale)
    if current.scan ~= scan then
      return
    end
    index.publish()
    if force then
      M.notes.flush()
    end
    return index.summary(#files)
  end, function(err, summary)
    if state ~= current or current.scan ~= scan then
      return
    end
    current.scan = nil
    if err then
      task:finish("failed", "Indexing failed")
      if state == current and not current.ready then
        M.shutdown()
      end
      return log.err("[cache] scan failed: %s", err)
    end
    task:finish("success", summary)
    if state == current and not current.ready then
      mark_ready()
    end
    if state == current and on_done then
      on_done(summary)
    end
  end)
end

---Run `fn` now if cache ready, else queue until initial scan finishes.
---@param fn fun()
function M.when_ready(fn)
  if not state then
    return fn()
  end
  if state.ready then
    return fn()
  end
  state.pending[#state.pending + 1] = fn
end

---@return boolean
function M.is_ready()
  return state ~= nil and state.ready
end

--- With a source path, only offer this store if it indexes that workspace.
---@param path string|obsidian.Path?
---@return boolean
function M.is_enabled(path)
  if not state then
    return false
  end
  local canonical = path and canonical_path(path) or nil
  return (not canonical or is_in_vault(canonical)) and Workspace.dir(path) == state.vault
end

---Return a version that changes whenever cached rows are mutated.
---@return integer
function M.generation()
  return generation
end

---Register a cache backend.
---@param name string
---@param backend obsidian.cache.Backend
function M.register_backend(name, backend)
  backends[name] = backend
end

---Alias for register_backend(), matching other backend registries.
---@param name string
---@param backend obsidian.cache.Backend
function M.register(name, backend)
  M.register_backend(name, backend)
end

---@param name string?
---@return obsidian.cache.Backend?
function M.get_backend(name)
  local backend = backends[name or "json"]
  ---@cast backend obsidian.cache.Backend?
  return backend
end

---@param opts obsidian.config.CacheOpts
---@param root string|obsidian.Path? The incoming workspace on a transition, not necessarily the visible buffer's root.
function M.setup(opts, root)
  opts = opts or {}
  if opts.enabled == false then
    M.shutdown()
    return
  end

  M.shutdown()

  local vault = canonical_path(root or Workspace.current().root)
  local stdpath_cache = vim.fn.stdpath "cache"
  ---@cast stdpath_cache string
  local cache_root = vim.fs.joinpath(stdpath_cache, "obsidian.nvim", vim.fn.sha256(vault):sub(1, 16))
  local cache_path = vim.fs.joinpath(cache_root, "index.json")

  local backend_name = opts.backend or "json"
  if backend_name == "json" then
    vim.fn.mkdir(cache_root, "p")
  end
  local backend_impl = M.get_backend(backend_name)
  if not backend_impl then
    error("cache: unknown backend '" .. tostring(backend_name) .. "'")
  end
  local backend = backend_impl.open(
    vim.tbl_extend("force", vim.deepcopy(opts), { path = cache_path, root = cache_root, vault = vault })
  )

  state = {
    backend = backend,
    vault = vault,
    flush_timer = nil,
    unregister = nil,
    ready = false,
    pending = {},
  }

  state.unregister = watchfiles.register_handler(function(events)
    on_events(events)
  end)

  local setup_state = state
  vim.schedule(function()
    if state == setup_state and not setup_state.scan and not setup_state.ready then
      start_scan(setup_state, false)
    end
  end)

  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = vim.api.nvim_create_augroup("obsidian-cache-flush", { clear = true }),
    callback = function()
      M.shutdown()
    end,
  })
end

function M.shutdown()
  if not state then
    return
  end
  stop_flush_timer(state)
  if state.scan then
    state.scan.cancel()
  end
  if state.unregister then
    state.unregister()
    state.unregister = nil
  end
  if state.backend then
    pcall(function()
      if state.backend.close then
        state.backend:close()
      end
    end)
  end
  state = nil
  generation = generation + 1
end

-- ──────────────────────────────────────────────────────────────────────────────
-- Notes repository (CRUD)
-- ──────────────────────────────────────────────────────────────────────────────

---@class obsidian.cache.NotesRepo
M.notes = {}

---@param row obsidian.cache.Row?
---@return boolean
local function is_note_row(row)
  return row ~= nil and row.kind == "note"
end

---@param row obsidian.cache.Row?
---@return boolean
local function is_attachment_row(row)
  return row ~= nil and row.kind == "attachment"
end

---@param predicate fun(row: obsidian.cache.Row?): boolean
---@return integer
local function count_rows(predicate)
  if not state or not state.ready then
    return 0
  end
  local count = 0
  for _, row in pairs(state.backend:all()) do
    if predicate(row) then
      count = count + 1
    end
  end
  return count
end

---Count cached outgoing links that target `note`.
---@param note obsidian.Note
---@return integer
function M.notes.backlink_count(note)
  if not state or not state.ready or not M.is_enabled(note.path) then
    return 0
  end

  local refs = {}
  for _, ref in ipairs(note:get_reference_paths { urlencode = true }) do
    refs[ref:lower()] = true
  end

  local count = 0
  for _, row in pairs(state.backend:all()) do
    for _, link in ipairs(row.links_out or {}) do
      local target = link.target:gsub("^%./", ""):gsub("^/", ""):lower()
      if refs[target] then
        count = count + 1
      end
    end
  end
  return count
end

---Find cached headings whose original text or normalized anchor contains `query`.
---@param query string?
---@return obsidian.cache.HeadingRow[]
function M.notes.find_headings(query)
  if not state or not state.ready then
    return {}
  end

  local needle = vim.fn.tolower(vim.trim(query or ""))
  local results = {}
  for path, row in pairs(state.backend:all()) do
    for _, heading in ipairs(row.headings or {}) do
      local searchable = heading.header .. " " .. heading.anchor
      if needle == "" or vim.fn.tolower(searchable):find(needle, 1, true) then
        results[#results + 1] = vim.tbl_extend("force", heading, { path = path })
      end
    end
  end

  table.sort(results, function(a, b)
    if a.path ~= b.path then
      return a.path < b.path
    end
    return a.line < b.line
  end)
  return results
end

---@param path string  absolute path
---@return obsidian.cache.NoteRow
function M.notes.get(path)
  assert(state and state.ready, "cache not ready")
  local row = state.backend:get(canonical_path(path))
  if not is_note_row(row) then
    error("cache: no note at " .. path)
  end
  ---@cast row obsidian.cache.NoteRow
  return row
end

---@param path string
---@return obsidian.cache.NoteRow?
function M.notes.find(path)
  if not state or not state.ready then
    return nil
  end
  local row = state.backend:get(canonical_path(path))
  if is_note_row(row) then
    ---@cast row obsidian.cache.NoteRow
    return row
  end
end

---@return table<string, obsidian.cache.NoteRow>
function M.notes.all()
  assert(state and state.ready, "cache not ready")
  local rows = {}
  for path, row in pairs(state.backend:all()) do
    if is_note_row(row) then
      ---@cast row obsidian.cache.NoteRow
      rows[path] = row
    end
  end
  return rows
end

---@return integer
function M.notes.count()
  return count_rows(is_note_row)
end

---@param path string
---@return string
function M.notes.basename(path)
  return vim.fn.fnamemodify(path, ":t:r")
end

---@param row table  must include `path`
function M.notes.upsert(row)
  assert(state, "cache not initialized")
  assert(row.path, "row.path required")
  local path = canonical_path(row.path)
  assert(is_in_vault(path), "cache: path outside indexed vault: " .. path)
  row = vim.deepcopy(row)
  row.path = nil
  row.kind = "note"
  state.backend:put(path, row)
  record_change(path)
end

---@param path string
---@param patch table
function M.notes.update(path, patch)
  assert(state, "cache not initialized")
  path = canonical_path(path)
  local row = state.backend:get(path)
  if not is_note_row(row) then
    error("cache: no note at " .. path)
  end
  -- Published rows are snapshots: derived indexes compare their identity.
  ---@cast row obsidian.cache.NoteRow
  row = vim.tbl_extend("force", row, patch)
  row.kind = "note"
  state.backend:put(path, row)
  record_change(path)
end

---@param path string
function M.notes.delete(path)
  if not state then
    return
  end
  path = canonical_path(path)
  if is_note_row(state.backend:get(path)) then
    state.backend:delete(path)
    record_change(path)
  end
end

---Refresh one note directly from disk.
---@param path string
function M.notes.refresh(path)
  reindex_one(path)
end

---Replace a cached note path after a successful filesystem rename.
---@param old_path string
---@param new_path string
function M.notes.rename(old_path, new_path)
  rename_one(old_path, new_path)
end

---Force flush to disk (otherwise debounced).
function M.notes.flush()
  if state and state.backend and state.backend.flush then
    stop_flush_timer(state)
    state.backend:flush()
  end
end

---Force a synchronous full rebuild for callers that immediately read the index.
function M.notes.reindex()
  if not state then
    return
  end
  if state.scan then
    state.scan.cancel()
  end
  local index = new_index(state, true)
  for path in fs.walk(state.vault, scan_opts()) do
    index.inspect(path)
  end
  for path in pairs(state.backend:all()) do
    index.check_stale(path)
  end
  index.publish()
  if not state.ready then
    mark_ready()
  end
end

---Rebuild in batches, then flush before reporting success.
---@param on_done fun(summary: string)
function M.notes.reindex_async(on_done)
  if state then
    start_scan(state, true, on_done)
  end
end

-- ──────────────────────────────────────────────────────────────────────────────
-- Attachments repository (read-only)
-- ──────────────────────────────────────────────────────────────────────────────

---@class obsidian.cache.AttachmentsRepo
M.attachments = {}

---@param path string
---@return obsidian.cache.AttachmentRow
function M.attachments.get(path)
  assert(state and state.ready, "cache not ready")
  local row = state.backend:get(canonical_path(path))
  if not is_attachment_row(row) then
    error("cache: no attachment at " .. path)
  end
  ---@cast row obsidian.cache.AttachmentRow
  return row
end

---@param path string
---@return obsidian.cache.AttachmentRow?
function M.attachments.find(path)
  if not state or not state.ready then
    return nil
  end
  local row = state.backend:get(canonical_path(path))
  if is_attachment_row(row) then
    ---@cast row obsidian.cache.AttachmentRow
    return row
  end
end

---@return table<string, obsidian.cache.AttachmentRow>
function M.attachments.all()
  assert(state and state.ready, "cache not ready")
  local rows = {}
  for path, row in pairs(state.backend:all()) do
    if is_attachment_row(row) then
      ---@cast row obsidian.cache.AttachmentRow
      rows[path] = row
    end
  end
  return rows
end

---@return integer
function M.attachments.count()
  return count_rows(is_attachment_row)
end

---@param path string
---@return string
function M.attachments.basename(path)
  return vim.fs.basename(path)
end

return M
