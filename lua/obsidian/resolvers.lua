local vim_uri = require("obsidian.compat").uri
local log = require "obsidian.log"
local picker = require "obsidian.picker"
local date = require "obsidian.date"
local uri = require "obsidian.uri"

local M = {}

--- Maximum display characters for note preview titles.
local MAX_TITLE_CHARS = 80

---@class obsidian.resolver.AttachmentCtx
---@field bufnr integer
---@field source string|?
---@field intent string

---@class obsidian.resolver.AttachmentResult
---@field path string Local filepath, file URI, or URL accepted by `obsidian.attachment.add`.

---@class obsidian.resolver.DateCtx
---@field intent string
---@field cadence string|?
---@field offset_start integer|?
---@field offset_end integer|?
---@field default_timestamp integer|?
---@field bufnr integer? Source note for set_property.
---@field key string? Property name for set_property.

---@class obsidian.resolver.DateResult
---@field timestamp integer Unix timestamp.
---@field precision string|?
---@field label string|?
---@field offset integer|?

---@class obsidian.resolver.HintsCtx
---@field bufnr integer
---@field note obsidian.Note
---@field range lsp.Range|?

---@alias obsidian.resolver.HintsResult lsp.InlayHint[]
---@alias obsidian.resolver.Hints fun(ctx: obsidian.resolver.HintsCtx, done: fun(result: obsidian.resolver.HintsResult|?, err: string|?))

--- Context for the `note_preview` resolver.
---
---@class obsidian.resolver.NotePreviewCtx
---@field scope string Where the preview is displayed, e.g. `"lsp.completion"` (completion documentation).
---@field note obsidian.Note The note being previewed.
---@field label string|? The resolved link text to show at the top, if any.
---@field anchor obsidian.note.HeaderAnchor|? Heading anchor being linked to, if any.
---@field block obsidian.note.Block|? Block being linked to, if any.

--- Markdown documentation for a note preview.
---@alias obsidian.resolver.NotePreviewResult string

---@alias obsidian.Resolver obsidian.resolver.Resolver
---@alias obsidian.resolver.Resolver fun(ctx: table, done: fun(result: any, err: string|?))

---@type table<string, obsidian.resolver.Resolver>
M.builtin = {}

---@param src string
---@param done fun(result: obsidian.resolver.AttachmentResult|?, err: string|?)
local function resolve_attachment_source(src, done)
  src = vim.trim(src)
  if src == "" then
    done(nil)
    return
  end

  local is_uri, scheme = uri.is_uri(src)
  if is_uri and scheme then
    if scheme == "http" or scheme == "https" then
      done { path = src }
    elseif scheme == "file" then
      done { path = vim_uri.to_fname(src) }
    else
      done(nil, "Unknown URI format")
    end
    return
  end

  local expanded = vim.fn.expand(src)
  ---@cast expanded string
  local path = vim.fs.normalize(vim.fn.fnamemodify(expanded, ":p"))
  local stat = vim.uv.fs_stat(path)
  if stat and stat.type == "directory" then
    picker.find_files {
      dir = path,
      include_non_markdown = true,
      callback = function(paths)
        if paths[1] then
          done { path = paths[1] }
        end
      end,
    }
  else
    done { path = path }
  end
end

---@type obsidian.resolver.Resolver
M.builtin.attachment = function(ctx, done)
  if ctx.source ~= nil and vim.trim(ctx.source) ~= "" then
    resolve_attachment_source(ctx.source, done)
    return
  end

  vim.ui.input({ prompt = "Url or filepath", completion = "file" }, function(input)
    if not input then
      done(nil)
      return
    end
    resolve_attachment_source(input, done)
  end)
end

---@type obsidian.resolver.Resolver
M.builtin.date = function(ctx, done)
  if ctx.intent == "set_property" then
    -- Start at the current value (or today), then offer nearby calendar days.
    -- Use calendar arithmetic rather than 24h steps across DST changes.
    local base = os.date("*t", ctx.default_timestamp or os.time())
    ---@cast base std.osdate
    local function day(offset)
      return os.time { year = base.year, month = base.month, day = base.day + offset, hour = 12 }
    end
    local days = { day(0) }
    for offset = 1, 7 do
      days[#days + 1] = day(offset)
      days[#days + 1] = day(-offset)
    end
    picker.select(days, {
      prompt = "Date: " .. ctx.key,
      format_item = function(ts)
        return os.date("%Y-%m-%d", ts)
      end,
    }, function(entries)
      done(entries and entries[1] and { timestamp = entries[1], precision = "day" } or nil)
    end)
    return
  end
  if ctx.offset_start == nil or ctx.offset_end == nil then
    done {
      timestamp = ctx.default_timestamp or os.time(),
      precision = "day",
    }
    return
  end

  ---@type obsidian.picker.Entry[]
  local dailies = {}
  local daily = require "obsidian.daily"
  local source = require "obsidian._source"
  local options = Obsidian.opts
  for offset = ctx.offset_end, ctx.offset_start, -1 do
    local datetime = os.time() + (offset * 3600 * 24)
    local daily_path = daily.daily_note_path(datetime)
    local label = tostring(
      date.format(datetime, options.daily_notes.alias_format or "%A %B %-d, %Y", options.daily_notes.start_of_week)
    )
    if offset == 0 then
      label = label .. " @today"
    elseif offset == -1 then
      label = label .. " @yesterday"
    elseif offset == 1 then
      label = label .. " @tomorrow"
    end
    if not source.exists(daily_path) then
      label = label .. " ➡️ create"
    end
    dailies[#dailies + 1] = {
      user_data = {
        offset = offset,
        timestamp = datetime,
        label = label,
      },
      text = label,
      filename = tostring(daily_path),
    }
  end

  picker.select(dailies, {
    prompt = "Dailies",
    preview_item = function(entry)
      if source.exists(entry.filename) then
        return picker.preview_path(entry.filename)
      end

      local buf = vim.api.nvim_create_buf(false, true)
      vim.bo[buf].bufhidden = "wipe"
      vim.bo[buf].filetype = "markdown"
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "Select to create this daily note." })
      return { buf = buf }
    end,
  }, function(entries)
    if not entries or #entries == 0 then
      done(nil)
      return
    end
    local entry = entries[1]
    ---@cast entry { user_data: { timestamp: integer, label: string, offset: integer } }
    done {
      timestamp = entry.user_data.timestamp,
      precision = "day",
      label = entry.user_data.label,
      offset = entry.user_data.offset,
    }
  end)
end

---@type obsidian.resolver.Resolver
M.builtin.hints = function(ctx, done)
  done(require "obsidian.lsp.inlay_hints.link"(ctx.note, ctx.range))
end

--- Truncate a string to `max_chars` display characters, appending an ellipsis when truncated.
---
---@param text string
---@param max_chars integer
---@return string
local function truncate(text, max_chars)
  if vim.fn.strchars(text) > max_chars then
    return vim.fn.strcharpart(text, 0, max_chars - 1) .. "…"
  end
  return text
end

--- Extract a human-readable title for a note from already-loaded state.
---
--- Priority: frontmatter `title` metadata, then the first H1 heading from full
--- sections, already-loaded contents, or cached heading metadata. Never loads a
--- note from disk. Returns `nil` when the note has no semantic title.
---
---@param note obsidian.Note
---@return string|?
local function note_title(note)
  local metadata_title = note.metadata and note.metadata.title or nil
  if type(metadata_title) == "string" then
    metadata_title = vim.trim(metadata_title)
    if metadata_title ~= "" then
      return truncate(metadata_title, MAX_TITLE_CHARS)
    end
  elseif type(metadata_title) == "number" then
    return truncate(tostring(metadata_title), MAX_TITLE_CHARS)
  end

  for _, section in ipairs(note.sections or {}) do
    if section.level == 1 and section.header then
      return truncate(section.header, MAX_TITLE_CHARS)
    end
  end

  -- Prefer loaded contents over cached metadata without triggering disk I/O.
  local contents = rawget(note, "contents") or rawget(note, "__contents")
  if type(contents) == "table" and contents ~= vim.NIL then
    local document = note:parsed_document()
    local sections = require("obsidian.section").parse(contents, {
      start_row = document:body_start_row(),
      document = document,
    })
    for _, section in ipairs(sections) do
      if section.level == 1 and section.header then
        return truncate(section.header, MAX_TITLE_CHARS)
      end
    end
    return nil
  end

  return rawget(note, "__cached_h1")
end

--- Render the default note preview.
---
---@param ctx obsidian.resolver.NotePreviewCtx
---@return string
M.default_note_preview = function(ctx)
  local title
  if ctx.scope == "lsp.completion" then
    title = note_title(ctx.note)
  end
  return ctx.note:display_info {
    label = ctx.label,
    anchor = ctx.anchor,
    block = ctx.block,
    title = title and truncate(title, MAX_TITLE_CHARS) or nil,
  }
end

---@type obsidian.Resolver
M.builtin.note_preview = function(ctx, done)
  done(M.default_note_preview(ctx))
end

---@param name string
---@param ctx table|?
---@param done fun(result: any, err: string|?)
M.resolve = function(name, ctx, done)
  ctx = ctx or {}
  local resolver = Obsidian.opts.resolvers and Obsidian.opts.resolvers[name] or nil
  resolver = resolver or M.builtin[name]
  if not resolver then
    local err = "No resolver registered for '" .. name .. "'"
    log.err("%s", err)
    done(nil, err)
    return
  end

  local called = false
  local function once(result, err)
    if called then
      return
    end
    called = true
    if err then
      log.err("%s", err)
    end
    done(result, err)
  end

  local ok, err = pcall(resolver, ctx, once)
  if not ok then
    once(nil, tostring(err))
  end
end

return M
