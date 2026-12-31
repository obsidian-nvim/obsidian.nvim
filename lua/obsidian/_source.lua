-- Internal working set for Note.get and semantic searches. Build indexes
-- from disk only. A draft replaces its entire path, even for empty results.
local documents = require "obsidian.document"
local filetypes = require "obsidian.filetypes"
local fs = require "obsidian.fs"
local Path = require "obsidian.path"
local Workspace = require "obsidian.workspace"
local values = require("obsidian.cache.volatile").buffer_values { max_entries_per_buffer = 1 }

local M = {}

-- bufnr() also accepts patterns and partial names. Never borrow another file's
-- contents (or create/load a buffer) when looking up an exact destination.
---@param path string|obsidian.Path
---@return integer?
function M.buffer(path)
  local name = tostring(path)
  if name == "" then
    return
  end
  local ok, buf = pcall(vim.fn.bufnr, name)
  if ok and buf > 0 and vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].buftype == "" then
    local actual = vim.api.nvim_buf_get_name(buf)
    if actual == name or (actual ~= "" and Path.new(actual):resolve() == Path.new(name):resolve()) then
      return buf
    end
  end
end

---Whether a path already names a file or a never-written note buffer.
---@param path string|obsidian.Path
---@return boolean
function M.exists(path)
  return Path.new(path):is_file() or M.buffer(path) ~= nil
end

---Read-only lines for previews that don't need syntax.
---@param path string|obsidian.Path
---@return string[]?
function M.lines(path)
  local buf = M.buffer(path)
  if buf then
    return vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  end
  return (fs.read_lines(path))
end

---@param src integer|string|obsidian.Path Buffer number (0 for current) or exact path.
---@return obsidian.parse.Document?
function M.document(src)
  if type(src) == "number" then
    return documents.get(src)
  end
  local buf = M.buffer(src)
  if buf then
    return documents.get(buf)
  end
  local lines = fs.read_lines(src)
  return lines and require("obsidian.parse.document").parse(lines) or nil
end

---@class obsidian._source.Draft
---@field path string
---@field bufnr integer
---@field document obsidian.parse.Document
---@field private derived table
local Draft = {}
Draft.__index = Draft

---Notes are mutable. Build a fresh one from the captured text, not vim.b.note
---or a second read of a buffer that may have changed since discovery.
---@param opts? obsidian.note.LoadOpts
---@return obsidian.Note
function Draft:note(opts)
  local lines = self.document.lines
  local note = require("obsidian.note").from_lines(
    lines,
    self.path,
    vim.tbl_extend("force", opts or {}, {
      document = self.document,
      max_lines = #lines,
    })
  )
  note.bufnr = self.bufnr
  rawset(note, "__document", self.document)
  return note
end

---Memoize a read-only projection for this revision. Include any options that
---affect the projection in its key. An empty result still shadows disk.
function Draft:derive(key, build)
  if self.derived[key] == nil then
    self.derived[key] = build(self)
  end
  return self.derived[key]
end

local function metadata(draft)
  return require("obsidian.cache.note").from_document(draft.path, draft.document) or {}
end

function Draft:row()
  return self:derive("metadata", metadata)
end

-- A clean transition alone doesn't mean a warm disk index has caught up.
-- Retire observed drafts on the corresponding disk event, reload or detach.
-- A still-modified buffer always wins, including over an external deletion.
require("obsidian.lsp.watchfiles").register_handler(function(events)
  ---@cast events table[]
  for _, event in ipairs(events) do
    for _, path in pairs { event.path, event.old_path, event.new_path } do
      local buf = M.buffer(path)
      if buf and not vim.bo[buf].modified then
        values:invalidate(buf)
      end
    end
  end
end)

local function draft_for(buf, visible)
  if not vim.api.nvim_buf_is_loaded(buf) or vim.bo[buf].buftype ~= "" then
    return
  end
  local name = vim.api.nvim_buf_get_name(buf)
  if filetypes.kind(name) ~= "note" then
    return
  end
  local version = { epoch = name, revision = vim.api.nvim_buf_get_changedtick(buf) }
  local draft = values:get(buf, "draft", version)
  if not draft and not vim.bo[buf].modified then
    return
  end
  local path = draft and draft.path or tostring(Path.new(name):resolve())
  if not visible(path) then
    return
  end
  if not draft then
    draft = setmetatable({ path = path, bufnr = buf, document = documents.get(buf), derived = {} }, Draft)
    values:set(buf, "draft", version, draft)
  end
  return draft
end

---Take a query-time snapshot of just the replacements and additions. No
---autocmd per edit, no scan of the vault, no parsing clean open files.
---@param dir string|obsidian.Path
---@param opts? {include_templates?: boolean}
---@return table<string, obsidian._source.Draft>
function M.overlays(dir, opts)
  dir = tostring(dir)
  local ws = Workspace.find(dir)
  local root = ws and tostring(ws.root) or dir
  local config = ws and Workspace.options(ws)
  local config_dir = config and config.sync and config.sync.config_dir or ".obsidian"
  local ignored
  local function visible(path)
    local rel = vim.fs.relpath(root, path)
    if not rel or not vim.fs.relpath(dir, path) or rel:match "^[^/]+" == config_dir then
      return false
    end
    ignored = ignored or fs.file_ignore_checker(root, opts and opts.include_templates and "file" or "note")
    return not ignored(rel)
  end
  local active = {}
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    local draft = draft_for(buf, visible)
    if draft then
      active[draft.path] = draft
    end
  end
  return active
end

---Merge disk candidates with the working set before loading notes. Preserve
---disk order, remove stale hits, then append new matches deterministically.
---@param paths string[]
---@param drafts table<string, obsidian._source.Draft>
---@param matches? fun(draft: obsidian._source.Draft): boolean
---@return string[]
function M.paths(paths, drafts, matches)
  if not next(drafts) then
    return paths
  end
  local extra = {}
  for path, draft in pairs(drafts) do
    if not matches or matches(draft) then
      extra[path] = true
    end
  end
  local result = {}
  for _, path in ipairs(paths) do
    if not drafts[path] or extra[path] then
      result[#result + 1] = path
      extra[path] = nil
    end
  end
  local added = vim.tbl_keys(extra)
  table.sort(added)
  return vim.list_extend(result, added)
end

---A small dependency token for name-based indexes. Body-only edits must
---not force a rebuild of the entire vault's symbol table.
---@param dir string
---@return table<string, string[]>
function M.aliases(dir)
  local aliases = {}
  for path, draft in pairs(M.overlays(dir)) do
    aliases[path] = draft:derive("aliases", function(snapshot)
      if not snapshot.document.frontmatter then
        return {}
      end
      local ok, note = pcall(snapshot.note, snapshot)
      return ok and note.aliases or {}
    end)
  end
  return aliases
end

---The repository returns a fresh path map. Replace entries, never mutate a
---persisted row. Call only with the metadata cache ready for this vault.
---@param dir string|obsidian.Path
---@return table<string, table>
function M.rows(dir)
  local cache = require "obsidian.cache"
  assert(cache.is_enabled(dir), "cache belongs to a different workspace")
  local rows = cache.notes.all()
  if tostring(dir) ~= Workspace.dir(dir) then
    for path in pairs(rows) do
      if not vim.fs.relpath(tostring(dir), path) then
        rows[path] = nil
      end
    end
  end
  for path, draft in pairs(M.overlays(dir, { include_templates = true })) do
    rows[path] = draft:row()
  end
  return rows
end

return M
