---@alias obsidian.Logger obsidian.log.Logger
---@class obsidian.log.Logger
local log = {}

log._log_level = vim.log.levels.INFO

---@param t table
---@return boolean
local function has_tostring(t)
  local mt = getmetatable(t)
  return mt ~= nil and mt.__tostring ~= nil
end

---@param msg string
---@return any[]
local function message_args(msg, ...)
  local args = { ... }
  local n_args = select("#", ...)
  local num_directives = select(2, string.gsub(msg, "%%", "")) - 2 * select(2, string.gsub(msg, "%%%%", ""))

  -- Some elements might be nil, so we can't use 'ipairs'.
  local out = {}
  for i = 1, n_args do
    local v = args[i]
    if v == nil then
      out[i] = tostring(v)
    elseif type(v) == "table" and not has_tostring(v) then
      out[i] = vim.inspect(v)
    else
      out[i] = v
    end
  end

  -- If were short formatting args relative to the number of directives, add "nil" strings on.
  if n_args < num_directives then
    for i = n_args + 1, num_directives do
      out[i] = "nil"
    end
  end

  return out
end

---@param level integer
log.set_level = function(level)
  log._log_level = level
end

---@type vim.Log?
local native_log
local logged_once = {}
local writers = {
  [vim.log.levels.TRACE] = "trace",
  [vim.log.levels.DEBUG] = "debug",
  [vim.log.levels.INFO] = "info",
  [vim.log.levels.WARN] = "warn",
  [vim.log.levels.ERROR] = "error",
}

local function log_msg(msg, level, once)
  -- The wrapper filters messages itself, including the special nil-level case.
  -- Avoid applying a second, different filter in the native logger.
  local writer = writers[level or vim.log.levels.INFO]
  if type(vim.log.new) == "function" and writer and (not once or not logged_once[msg]) then
    if not native_log then
      native_log = vim.log.new { name = "obsidian.nvim", level = vim.log.levels.TRACE }
    end
    native_log[writer](msg)
    if once then
      logged_once[msg] = true
    end
  end

  local notify = once and vim.notify_once or vim.notify
  notify(msg, level, { title = "Obsidian.nvim" })
end

--- Log a message.
---
---@param msg any
---@param level integer|?
log.log = function(msg, level, ...)
  if level == nil or log._log_level == nil or level >= log._log_level then
    ---@type string
    local notify_msg = string.format(tostring(msg), unpack(message_args(tostring(msg), ...)))
    ---@type integer?
    local notify_level = level
    if vim.in_fast_event() then
      vim.schedule(function()
        ---@diagnostic disable-next-line: param-type-mismatch
        log_msg(notify_msg, notify_level)
      end)
    else
      log_msg(notify_msg, notify_level)
    end
  end
end

---Log a message only once.
---
---@param msg any
---@param level integer|?
log.log_once = function(msg, level, ...)
  if level == nil or log._log_level == nil or level >= log._log_level then
    ---@type string
    local notify_msg = string.format(tostring(msg), unpack(message_args(tostring(msg), ...)))
    ---@type integer?
    local notify_level = level
    if vim.in_fast_event() then
      vim.schedule(function()
        ---@diagnostic disable-next-line: param-type-mismatch
        log_msg(notify_msg, notify_level, true)
      end)
    else
      log_msg(notify_msg, notify_level, true)
    end
  end
end

---@param msg string
log.debug = function(msg, ...)
  log.log(msg, vim.log.levels.DEBUG, ...)
end

---@param msg string
log.info = function(msg, ...)
  log.log(msg, vim.log.levels.INFO, ...)
end

---@param msg string
log.warn = function(msg, ...)
  log.log(msg, vim.log.levels.WARN, ...)
end

---@param msg string
log.warn_once = function(msg, ...)
  log.log_once(msg, vim.log.levels.WARN, ...)
end

---@param msg string
log.err = function(msg, ...)
  log.log(msg, vim.log.levels.ERROR, ...)
end

log.error = log.err

---@param msg string
log.err_once = function(msg, ...)
  log.log_once(msg, vim.log.levels.ERROR, ...)
end

log.error_once = log.err_once

return log
