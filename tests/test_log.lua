local new_set, eq = MiniTest.new_set, MiniTest.expect.equality

local original = {}
local notifications, entries, created, scheduled, logger
local T = new_set {
  hooks = {
    pre_case = function()
      original.new = vim.log.new
      original.notify = vim.notify
      original.notify_once = vim.notify_once
      original.in_fast_event = vim.in_fast_event
      original.schedule = vim.schedule
      notifications, entries, created, scheduled = {}, {}, {}, {}
      vim.notify = function(msg, level, opts)
        notifications[#notifications + 1] = { msg, level, opts.title, false }
      end
      vim.notify_once = function(msg, level, opts)
        notifications[#notifications + 1] = { msg, level, opts.title, true }
      end
      vim.log.new = function(opts)
        created[#created + 1] = opts
        local native = {}
        for _, name in ipairs { "trace", "debug", "info", "warn", "error" } do
          native[name] = function(msg)
            entries[#entries + 1] = { name, msg }
          end
        end
        return native
      end
      logger = assert(loadfile "lua/obsidian/log.lua")()
    end,
    post_case = function()
      vim.log.new = original.new
      vim.notify = original.notify
      vim.notify_once = original.notify_once
      vim.in_fast_event = original.in_fast_event
      vim.schedule = original.schedule
    end,
  },
}

T["writes formatted messages at each level and preserves notifications"] = function()
  logger.set_level(vim.log.levels.TRACE)
  logger.log("trace %s", vim.log.levels.TRACE, "value")
  logger.debug("debug %s %s", nil, "end")
  logger.info("info %s", { item = 1 })
  logger.warn("warn %d", 3)
  logger.err "error"
  logger.log(123, nil)

  eq({ name = "obsidian.nvim", level = vim.log.levels.TRACE }, created[1])
  eq(1, #created)
  eq({
    { "trace", "trace value" },
    { "debug", "debug nil end" },
    { "info", "info {\n  item = 1\n}" },
    { "warn", "warn 3" },
    { "error", "error" },
    { "info", "123" },
  }, entries)
  eq({ "warn 3", vim.log.levels.WARN, "Obsidian.nvim", false }, notifications[4])
  eq({ "123", nil, "Obsidian.nvim", false }, notifications[6])
end

T["filters before creating the logger and follows level changes"] = function()
  logger.set_level(vim.log.levels.ERROR)
  logger.warn "hidden"
  eq({}, created)
  logger.err "visible"
  logger.set_level(vim.log.levels.DEBUG)
  logger.debug "now visible"
  logger.set_level(vim.log.levels.OFF)
  logger.info "hidden again"
  -- An unspecified level has historically bypassed the wrapper's filter.
  logger.log("unspecified", nil)
  eq({ { "error", "visible" }, { "debug", "now visible" }, { "info", "unspecified" } }, entries)
  eq(3, #notifications)
end

T["supports older Neovim without the native logging API"] = function()
  vim.log.new = nil
  logger.info("hello %s", "world")
  logger.warn_once "once"
  eq({}, created)
  eq({}, entries)
  eq({ "hello world", vim.log.levels.INFO, "Obsidian.nvim", false }, notifications[1])
  eq({ "once", vim.log.levels.WARN, "Obsidian.nvim", true }, notifications[2])
end

T["once calls write once and use notify_once"] = function()
  logger.warn_once("warning %s", "one")
  logger.warn_once("warning %s", "one")
  logger.err_once("warning %s", "one")
  logger.err_once "other"
  logger.warn "warning one"
  eq({ { "warn", "warning one" }, { "error", "other" }, { "warn", "warning one" } }, entries)
  eq(true, notifications[1][4])
  eq(true, notifications[2][4])
  eq(false, notifications[5][4])
end

T["defers logging and notifications in fast events"] = function()
  vim.in_fast_event = function()
    return true
  end
  vim.schedule = function(callback)
    scheduled[#scheduled + 1] = callback
  end
  logger.info("scheduled %s", "message")
  logger.err_once "scheduled once"
  eq({}, entries)
  eq({}, notifications)
  eq(2, #scheduled)
  scheduled[1]()
  scheduled[2]()
  eq({ { "info", "scheduled message" }, { "error", "scheduled once" } }, entries)
  eq(true, notifications[2][4])
end

T["writes to a real native log file when available"] = function()
  if type(original.new) ~= "function" then
    return
  end
  local name = "obsidian-test-" .. vim.fn.fnamemodify(vim.fn.tempname(), ":t")
  local path = vim.fn.stdpath "log" .. "/" .. name:lower() .. ".log"
  local native
  vim.log.new = function(opts)
    opts.name = name
    native = original.new(opts)
    return native
  end
  local ok, err = pcall(function()
    logger.warn("file message %d", 42)
    logger.set_level(vim.log.levels.ERROR)
    logger.warn "filtered file message"
    logger.err_once "single file message"
    logger.err_once "single file message"
    local lines = vim.fn.readfile(path)
    local contents = table.concat(lines, "\n")
    eq(true, contents:find("file message 42", 1, true) ~= nil)
    eq(true, contents:find("[WARN]", 1, true) ~= nil)
    eq(false, contents:find("filtered file message", 1, true) ~= nil)
    local _, count = contents:gsub("single file message", "")
    eq(1, count)
  end)
  if native and native.logfile then
    native.logfile:close()
  end
  vim.fn.delete(path)
  assert(ok, err)
end

return T
