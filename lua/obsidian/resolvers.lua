local log = require "obsidian.log"
local picker = require "obsidian.picker"
local date = require "obsidian.date"
local uri = require "obsidian.uri"

local M = {}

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

---@alias obsidian.Resolver obsidian.resolver.Resolver
---@alias obsidian.resolver.Resolver fun(ctx: table, done: fun(result: table|?, err: string|?))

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
      done { path = vim.uri_to_fname(src) }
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
    if not daily_path:is_file() then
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
      if vim.uv.fs_stat(entry.filename) then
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

---@param name string
---@param ctx table|?
---@param done fun(result: table|?, err: string|?)
M.resolve = function(name, ctx, done)
  ctx = ctx or {}
  local resolver = Obsidian.opts.resolvers and Obsidian.opts.resolvers[name] or nil
  resolver = resolver or M.builtin[name]
  if not resolver then
    local err = "No resolver registered for '" .. name .. "'"
    log.err(err)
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
      log.err(err)
    end
    done(result, err)
  end

  local ok, err = pcall(resolver, ctx, once)
  if not ok then
    once(nil, tostring(err))
  end
end

return M
