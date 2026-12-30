local M = {}

local gitignore = require("obsidian.lib.glob").gitignore
local ignore = require "obsidian.ignore"
local Workspace = require "obsidian.workspace"
local filetypes = require "obsidian.filetypes"

local function split_path(path)
  local parts = {}
  for part in path:gmatch "[^/]+" do
    parts[#parts + 1] = part
  end
  return parts
end

---Unlike vim.fs.relpath, allow paths outside the base directory via `..`.
---@param base string
---@param target string
---@return string
function M.relpath(base, target)
  local base_parts = split_path(vim.fs.normalize(vim.fs.abspath(base)))
  local target_parts = split_path(vim.fs.normalize(vim.fs.abspath(target)))

  local i = 1
  while i <= #base_parts and base_parts[i] == target_parts[i] do
    i = i + 1
  end

  local parts = {}
  for _ = i, #base_parts do
    parts[#parts + 1] = ".."
  end
  for j = i, #target_parts do
    parts[#parts + 1] = target_parts[j]
  end
  return #parts > 0 and table.concat(parts, "/") or "."
end

---Read a file without translating any bytes.
---@param path string|obsidian.Path
---@return string? contents
---@return string? err
function M.read_file(path)
  local file, err = io.open(tostring(path), "rb")
  if not file then
    return nil, err
  end
  local contents, read_err = file:read "*a"
  file:close()
  return contents, read_err
end

---Read up to `max_lines` lines, normalizing line endings but preserving NUL bytes and any BOM.
---@param path string|obsidian.Path
---@param max_lines? integer
---@return string[]? lines
---@return string? err
---@return boolean? endofline Whether the last line read ended in LF.
function M.read_lines(path, max_lines)
  local file, err = io.open(tostring(path), "rb")
  if not file then
    return nil, err
  end

  local lines, fragments = {}, {}
  local read_err
  -- LuaJIT's line reads truncate at NUL bytes. Read byte chunks so the line
  -- limit still avoids loading the rest of the file.
  while not max_lines or #lines < max_lines do
    local chunk
    chunk, read_err = file:read(8192)
    if not chunk then
      break
    end
    local pos = 1
    while pos <= #chunk do
      local newline = chunk:find("\n", pos, true)
      if not newline then
        fragments[#fragments + 1] = chunk:sub(pos)
        break
      end
      local line = chunk:sub(pos, newline - 1)
      if #fragments > 0 then
        fragments[#fragments + 1] = line
        line = table.concat(fragments)
        fragments = {}
      end
      lines[#lines + 1] = line:gsub("\r$", "")
      if #lines == max_lines then
        break
      end
      pos = newline + 1
    end
  end
  file:close()
  if read_err then
    return nil, read_err
  end

  local endofline = #fragments == 0 and #lines > 0
  if #fragments > 0 then
    lines[#lines + 1] = table.concat(fragments):gsub("\r$", "")
  end
  return lines, nil, endofline
end

---@param file file
---@param path string
---@param contents string
---@return boolean? ok
---@return string? err
local function write_and_close(file, path, contents)
  local write_call_ok, write_result, write_err = pcall(file.write, file, contents)
  local close_call_ok, close_result, close_err = pcall(file.close, file)

  local failure
  if not write_call_ok then
    failure = "write failed: " .. tostring(write_result)
  elseif not write_result then
    failure = "write failed: " .. tostring(write_err)
  end

  local close_failure
  if not close_call_ok then
    close_failure = "close failed: " .. tostring(close_result)
  elseif not close_result then
    close_failure = "close failed: " .. tostring(close_err)
  end

  if failure and close_failure then
    return nil, ("cannot write '%s': %s; %s"):format(path, failure, close_failure)
  elseif failure then
    return nil, ("cannot write '%s': %s"):format(path, failure)
  elseif close_failure then
    return nil, ("cannot write '%s': %s"):format(path, close_failure)
  end

  return true
end

---@param path string
---@param contents string
function M.write_file(path, contents)
  -- Preserve caller-provided line endings instead of Windows text-mode translation.
  local file, open_err = io.open(path, "wb")
  if not file then
    error(("cannot open '%s': %s"):format(path, tostring(open_err)), 0)
  end

  local ok, err = write_and_close(file, path, contents)
  if not ok then
    error(err, 0)
  end
end

---@param path string
---@param contents string
function M.atomic_write(path, contents)
  local tmp = path .. ".tmp"
  local file, open_err = io.open(tmp, "wb")
  if not file then
    error(("cannot open '%s': %s"):format(tmp, tostring(open_err)), 0)
  end

  local ok, err = write_and_close(file, tmp, contents)
  if not ok then
    vim.uv.fs_unlink(tmp)
    error(err, 0)
  end

  local renamed, rename_err = vim.uv.fs_rename(tmp, path)
  if not renamed then
    error("rename failed: " .. tostring(rename_err), 0)
  end
end

---@class obsidian.fs.WalkOpts
---@field hidden? boolean Include dotfiles and descend into dot-directories.
---@field gitignore? boolean Respect the root's `.gitignore` (default: true).
---@field ignore? boolean|fun(path: string, type: string): boolean Respect configured ignore filters, or provide a custom ignore predicate.
---@field predicate? fun(path: string, type: string): boolean Only yield entries accepted by this predicate.
---@field prune? fun(path: string): boolean Prune matching directories.
---@field depth? integer Maximum traversal depth.
---@field sort_by? obsidian.config.SortBy|false Sort key (default: path).
---@field sort_reversed? boolean Reverse the selected sort order.
---@field stat? boolean Populate stat metadata even when it is not needed for sorting.
---@field type? "file"|"directory"|"note" Select files (default), directories, or vault notes outside template and config folders.

---@class obsidian.fs.FindAsyncOpts: obsidian.fs.WalkOpts
---@field batch_size? integer Entries to inspect in each event-loop turn (default: 200).
---@field on_error? fun(err: string) Handle traversal failures in scheduled batches.

---@class obsidian.fs.WalkEntry
---@field path string
---@field relative_path string
---@field type string
---@field stat uv.fs_stat.result?

local function is_hidden(path)
  for part in path:gmatch "[^/\\]+" do
    if vim.startswith(part, ".") then
      return true
    end
  end
  return false
end

---@class obsidian.fs.GitignoreRecord
---@field parser obsidian.lib.Glob
---@field path string
---@field kind "file"|"directory"

---@param root string
---@return fun(relative_path: string, kind: string): boolean
local function gitignore_checker(root)
  ---@type table<string, obsidian.fs.GitignoreRecord|false>
  local records = {}

  ---@param base string
  ---@return obsidian.fs.GitignoreRecord?
  local function get_record(base)
    if records[base] == false then
      return nil
    elseif records[base] then
      return records[base]
    end

    local ignore_path = base == "" and vim.fs.joinpath(root, ".gitignore") or vim.fs.joinpath(root, base, ".gitignore")
    local lines = M.read_lines(ignore_path)
    if not lines then
      records[base] = false
      return nil
    end

    ---@type obsidian.fs.GitignoreRecord?
    local record
    if lines[1] then
      lines[1] = lines[1]:gsub("^\239\187\191", "")
    end
    local parser = gitignore(lines, { ignoreCase = true }, {
      type = function(path)
        return record and path == record.path and record.kind or "directory"
      end,
    })
    record = { path = "", kind = "file", parser = parser }
    records[base] = record
    return record
  end

  return function(relative_path, kind)
    local parts = vim.split(relative_path, "/", { plain = true })
    local ignored = false
    local base = ""

    -- A directory's own `.gitignore` applies to its children, not to the
    -- directory entry itself, hence the final path component is excluded.
    for i = 0, #parts - 1 do
      if i > 0 then
        base = table.concat(parts, "/", 1, i)
      end
      local record = get_record(base)
      if record then
        local local_path = table.concat(parts, "/", i + 1)
        record.path = local_path
        record.kind = kind
        local status = record.parser:status(vim.split(local_path, "/", { plain = true }))
        if status == "accepted" then
          ignored = true
        elseif status == "refused" then
          ignored = false
        end
      end
    end

    return ignored
  end
end

---@param entry obsidian.fs.WalkEntry
---@param sort_by obsidian.config.SortBy|false
---@return string|integer
local function sort_value(entry, sort_by)
  if sort_by == "modified" then
    return entry.stat and entry.stat.mtime.sec or 0
  elseif sort_by == "accessed" then
    return entry.stat and entry.stat.atime.sec or 0
  elseif sort_by == "created" then
    local time = entry.stat and (entry.stat.birthtime or entry.stat.ctime)
    return time and time.sec or 0
  else
    return string.lower(entry.relative_path)
  end
end

---@param root string
---@param opts obsidian.fs.WalkOpts
---@return fun(relative_path: string, kind: string): boolean
local function ignore_checker(root, opts)
  local is_gitignored = opts.gitignore ~= false and gitignore_checker(root)
  local notes_only = opts.type == "note"
  local ws = (notes_only or opts.ignore ~= false) and Workspace.find(root)
  local config = ws and Workspace.options(ws)
  local checker = config and opts.ignore ~= false and ignore._build_ignore_checker(config.file.ignore_filters or {})
  local templates_dir, config_dir
  if notes_only and ws then
    local templates = require("obsidian.api").templates_dir(ws)
    local sync = config and config.sync
    templates_dir = templates and vim.fs.relpath(root, tostring(templates))
    config_dir = vim.fs.relpath(root, vim.fs.joinpath(tostring(ws.root), sync and sync.config_dir or ".obsidian"))
  end
  local subdir = ws and vim.fs.relpath(tostring(ws.root), vim.uv.fs_realpath(root) or root)
  local prefix = subdir and subdir ~= "." and subdir .. "/" or ""
  return function(relative_path, kind)
    if kind == "directory" and (relative_path == templates_dir or relative_path == config_dir) then
      return true
    end
    if notes_only and kind == "file" and filetypes.kind(relative_path) ~= "note" then
      return true
    end
    if not opts.hidden and is_hidden(relative_path) then
      return true
    end
    if is_gitignored and is_gitignored(relative_path, kind) then
      return true
    end
    if type(opts.ignore) == "function" and opts.ignore(vim.fs.joinpath(root, relative_path), kind) then
      return true
    end
    return checker and checker:check(prefix .. relative_path) or false
  end
end

--- Apply the walker's ignore rules to individual files, including ancestors
--- that the walker would have pruned.
---@param root string
---@param entry_type? "file"|"note"
---@return fun(relative_path: string): boolean
function M.file_ignore_checker(root, entry_type)
  local ignored = ignore_checker(root, { type = entry_type })
  -- Like the parsed .gitignore files, these results live only as long as
  -- the checker. A rule change discards the entire checker.
  local directories = {}
  return function(relative_path)
    local parent = vim.fs.dirname(relative_path)
    if parent and parent ~= "." and directories[parent] == nil then
      directories[parent] = false
      for directory in vim.fs.parents(relative_path) do
        if directory ~= "." and ignored(directory, "directory") then
          directories[parent] = true
          break
        end
      end
    end
    return directories[parent] or ignored(relative_path, "file")
  end
end

---@param root string|obsidian.Path?
---@param opts obsidian.fs.WalkOpts?
---@return fun(): obsidian.fs.WalkEntry?, boolean
---@return obsidian.config.SortBy|false
local function scanner(root, opts)
  opts = opts or {}
  ---@cast opts obsidian.fs.WalkOpts
  root = vim.fs.normalize(vim.fs.abspath(tostring(root or Workspace.dir())))
  local ignored = ignore_checker(root, opts)
  local entry_type = opts.type == "directory" and "directory" or "file"
  local sort_by = opts.sort_by
  if sort_by == nil then
    sort_by = "path"
  end
  local needs_stat = opts.stat or sort_by == "modified" or sort_by == "accessed" or sort_by == "created"

  local iterator = vim.fs.dir(root, {
    depth = opts.depth or 2147483647,
    skip = function(relative_dir)
      local path = vim.fs.joinpath(root, relative_dir)
      return not ignored(relative_dir, "directory") and not (opts.prune and opts.prune(path))
    end,
  })

  local function next_entry()
    local relative_path, kind = iterator()
    if relative_path == nil or kind == nil then
      return nil, true
    end
    if kind == entry_type and not ignored(relative_path, kind) then
      local path = vim.fs.joinpath(root, relative_path)
      if not opts.predicate or opts.predicate(path, kind) then
        local entry = {
          path = path,
          relative_path = relative_path,
          type = kind,
          stat = needs_stat and vim.uv.fs_stat(path) or nil,
        }
        return entry, false
      end
    end
    return nil, false
  end

  return next_entry, sort_by
end

---@param entries obsidian.fs.WalkEntry[]
---@param opts obsidian.fs.WalkOpts
---@param sort_by obsidian.config.SortBy|false
local function sort_entries(entries, opts, sort_by)
  if sort_by ~= false then
    table.sort(entries, function(a, b)
      local a_value = sort_value(a, sort_by)
      local b_value = sort_value(b, sort_by)
      if a_value == b_value then
        a_value = string.lower(a.relative_path)
        b_value = string.lower(b.relative_path)
      end
      if opts.sort_reversed then
        return a_value > b_value
      else
        return a_value < b_value
      end
    end)
  end
end

--- Sort known file paths using the same keys as the filesystem walker.
---@param paths string[]
---@param opts obsidian.fs.WalkOpts
---@return string[]
function M.sort_paths(paths, opts)
  if opts.sort_by == false then
    return paths
  end
  local sort_by = opts.sort_by or "path"
  local needs_stat = sort_by ~= "path"
  local entries = vim.tbl_map(function(path)
    return { path = path, relative_path = path, type = "file", stat = needs_stat and vim.uv.fs_stat(path) or nil }
  end, paths)
  sort_entries(entries, opts, sort_by)
  return vim.tbl_map(function(entry)
    return entry.path
  end, entries)
end

---@param root string|obsidian.Path?
---@param opts obsidian.fs.WalkOpts?
---@return obsidian.fs.WalkEntry[]
local function collect(root, opts)
  opts = opts or {}
  local next_entry, sort_by = scanner(root, opts)
  local entries = {}
  while true do
    local entry, done = next_entry()
    if entry then
      entries[#entries + 1] = entry
    end
    if done then
      break
    end
  end
  sort_entries(entries, opts, sort_by)
  return entries
end

--- Check if a path has any hidden components, i.e. a dot-prefixed file or
--- directory anywhere along the path. Callers judging vault contents should
--- pass a path relative to their root, otherwise dot-prefixed ancestors of
--- the root (e.g. a vault under `~/.vaults/`) count as hidden too.
---
---@param path string|obsidian.Path
---@return boolean
M.is_hidden = function(path)
  return is_hidden(tostring(path))
end

--- Iterate recursively over filesystem entries.
---
--- Paths are absolute and deterministic by default. Traversal respects hidden
--- files, the root `.gitignore`, and vault ignore filters unless disabled.
---
---@param root string|obsidian.Path?
---@param opts obsidian.fs.WalkOpts?
---@return fun(): string?, string?, uv.fs_stat.result?
M.walk = function(root, opts)
  local entries = collect(root, opts)
  local i = 0
  return function()
    i = i + 1
    local entry = entries[i]
    if entry then
      return entry.path, entry.type, entry.stat
    end
  end
end

--- Collect paths returned by `walk()`.
---
---@param root string|obsidian.Path?
---@param opts obsidian.fs.WalkOpts?
---@return string[]
M.find_files = function(root, opts)
  local paths = {}
  for path in M.walk(root, opts) do
    paths[#paths + 1] = path
  end
  return paths
end

--- Collect files without blocking the event loop for the whole traversal.
---
--- The scan is split into batches and the final callback receives the same
--- deterministically sorted result as `find_files()`.
---
---@param root string|obsidian.Path?
---@param opts obsidian.fs.FindAsyncOpts?
---@param callback fun(paths: string[])
---@return fun() cancel
M.find_files_async = function(root, opts, callback)
  opts = opts or {}
  local next_entry, sort_by = scanner(root, opts)
  local entries = {}
  local batch_size = math.max(1, opts.batch_size or 200)
  local cancelled = false

  ---@return string[]?
  local function scan_batch()
    for _ = 1, batch_size do
      local entry, done = next_entry()
      if entry then
        entries[#entries + 1] = entry
      end
      if done then
        sort_entries(entries, opts, sort_by)
        return vim.tbl_map(function(item)
          return item.path
        end, entries)
      end
    end
    return nil
  end

  local function step()
    if cancelled then
      return
    end
    local ok, paths = pcall(scan_batch)
    if not ok then
      if opts.on_error then
        return opts.on_error(tostring(paths))
      end
      error(paths)
    elseif paths then
      callback(paths)
    else
      -- Let the TUI redraw and process input between traversal batches.
      vim.defer_fn(step, 1)
    end
  end

  vim.schedule(step)
  return function()
    cancelled = true
  end
end

--- Return an iterator over all notes in a vault directory.
---@param dir string|obsidian.Path?
---@return fun(): string?
M.dir = function(dir)
  return M.walk(dir, { type = "note", sort_by = false })
end

return M
