local log = require "obsidian.log"

local M = {}

---@param fn? fun(line: string)
---@return fun(data: string) emit
---@return fun() flush
local function line_buffer(fn)
  if not fn then
    return function() end, function() end
  end
  local buffer = ""
  local function emit(data)
    buffer = buffer .. data
    local lines = vim.split(buffer, "\n")
    if #lines > 1 then
      for i = 1, #lines - 1 do
        local line = lines[i]
        ---@cast line string
        fn(line)
      end
      buffer = lines[#lines] or ""
    end
  end
  local function flush()
    if buffer ~= "" then
      fn(buffer)
      buffer = ""
    end
  end
  return emit, flush
end

---@class obsidian.async.RunJobOpts
---@field stdin string|? data written to the job's stdin

---@param cmds string[]
---@param on_stdout function|? (string) -> nil
---@param on_exit function|? (integer) -> nil
---@param opts obsidian.async.RunJobOpts|?
M.run_job_async = function(cmds, on_stdout, on_exit, opts)
  opts = opts or {}
  local stderr_lines = false
  local emit_stdout, flush_stdout = line_buffer(on_stdout)

  local on_obj = function(obj)
    --- NOTE: commands like `rg` return a non-zero exit code when there are no matches, which is okay.
    --- So we only log no-zero exit codes as errors when there's also stderr lines.
    if obj.code > 0 and stderr_lines then
      log.err("Command '%s' exited with non-zero code %s. See logs for stderr.", cmds, obj.code)
    elseif stderr_lines then
      log.warn("Captured stderr output while running command '%s'. See logs for details.", cmds)
    end
    flush_stdout()
    if on_exit ~= nil then
      on_exit(obj.code)
    end
  end

  local function stdout(err, data)
    if err ~= nil then
      return log.err("Error running command '%s'\n:%s", cmds, err)
    end
    if data ~= nil then
      emit_stdout(data)
    end
  end

  local function stderr(err, data)
    if err then
      return log.err("Error running command '%s'\n:%s", cmds, err)
    elseif data ~= nil then
      if not stderr_lines then
        log.err("Captured stderr output while running command '%s'", cmds)
        stderr_lines = true
      end
      log.err("[stderr] %s", data)
    end
  end

  log.debug("Initializing job '%s'", cmds)

  local sys_obj = vim.system(cmds, { stdin = opts.stdin, stdout = stdout, stderr = stderr }, on_obj)

  return sys_obj
end

---@param fn function
---@param timeout integer (milliseconds)
M.throttle = function(fn, timeout)
  ---@type integer
  local last_call = 0
  ---@type uv.uv_timer_t?
  local timer = nil

  return function(...)
    if timer ~= nil then
      timer:stop()
      timer:close()
      timer = nil
    end

    local ms_remaining = timeout - (vim.uv.now() - last_call)

    if ms_remaining > 0 then
      local args = { ... }

      timer = vim.defer_fn(function()
        timer = nil
        last_call = vim.uv.now()
        fn(unpack(args))
      end, ms_remaining)
    else
      last_call = vim.uv.now()
      fn(...)
    end
  end
end

---Run an async function in a non-async context. The async function is expected to take a single
---callback parameter with the results. This function returns those results.
---
---On timeout, returns nil and (when supported) cancels the underlying job. The async function may
---optionally return an `obsidian.async.JobHandle` (or any table with a `kill` method) so that
---`block_on` can terminate the in-flight work instead of letting it run on past the timeout.
---
---@param async_fn_with_callback fun(cb: fun(...:any)): any
---@param timeout integer|?
---@return ...any results
M.block_on = function(async_fn_with_callback, timeout)
  local done = false
  local result = {}
  timeout = timeout or 2000

  local function collect_result(...)
    result = { ... }
    done = true
  end

  local handle = async_fn_with_callback(collect_result)

  vim.wait(timeout, function()
    return done
  end, 20, false)

  if not done then
    log.warn("block_on timed out after %dms; cancelling job", timeout)
    if handle and type(handle) == "table" and type(handle.kill) == "function" then
      pcall(handle.kill, handle, "sigterm")
    end
    return nil
  end

  return unpack(result)
end

local max_timeout = 30000

--- @param thread thread
--- @param on_finish fun(err: string?, ...:any)
--- @param ... any
local function resume(thread, on_finish, ...)
  --- @type {n: integer, [integer]: any}
  local ret = vim.F.pack_len(coroutine.resume(thread, ...))
  local stat = ret[1]

  if not stat then
    -- Coroutine had error
    on_finish(ret[2] --[[@as string]])
  elseif coroutine.status(thread) == "dead" then
    -- Coroutine finished
    on_finish(nil, unpack(ret, 2, ret.n))
  else
    local fn = ret[2]
    --- @cast fn function

    --- @type boolean, string?
    local ok, err = pcall(fn, function(...)
      resume(thread, on_finish, ...)
    end)

    if not ok then
      on_finish(err)
    end
  end
end

--- @param func async fun(): ...:any
--- @param on_finish? fun(err: string?, ...:any)
function M.run(func, on_finish)
  local res --- @type {n:integer, [integer]:any}?
  resume(coroutine.create(func), function(err, ...)
    res = vim.F.pack_len(err, ...)
    if on_finish then
      on_finish(err, ...)
    end
  end)

  return {
    --- @param timeout? integer
    --- @return any ... return values of `func`
    wait = function(_self, timeout)
      vim.wait(timeout or max_timeout, function()
        return res ~= nil
      end)
      assert(res, "timeout")
      if res[1] then
        error(res[1])
      end
      return unpack(res, 2, res.n)
    end,
  }
end

--- Asynchronous blocking wait
--- @async
--- @param argc integer
--- @param fun function
--- @param ... any func arguments
--- @return any ...
function M.await(argc, fun, ...)
  if not coroutine.running() then
    error "Async.await() must be called from an async function"
  end
  local args = vim.F.pack_len(...) --- @type {n:integer, [integer]:any}

  --- @param callback fun(...:any)
  return coroutine.yield(function(callback)
    args[argc] = callback
    fun(unpack(args, 1, math.max(argc, args.n)))
  end)
end

--- @async
--- @param max_jobs integer
--- @param funs (async fun())[]
function M.join(max_jobs, funs)
  if #funs == 0 then
    return
  end

  max_jobs = math.min(max_jobs, #funs)

  M.await(1, function(on_finish)
    local next_job, active, completed = 1, 0, 0
    -- Synchronous jobs must not recursively start the rest of the queue.
    local pumping = false
    ---@type fun()
    local pump
    local function run_next()
      active = active - 1
      completed = completed + 1
      if completed == #funs then
        on_finish()
      else
        pump()
      end
    end
    pump = function()
      if pumping then
        return
      end
      pumping = true
      while active < max_jobs and next_job <= #funs do
        local fn = assert(funs[next_job], "missing queued job")
        next_job = next_job + 1
        active = active + 1
        M.run(fn, run_next)
      end
      pumping = false
    end
    pump()
  end)
end

return M
