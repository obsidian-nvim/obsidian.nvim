local async = require "obsidian.async"
local M = {}

local interval_ns = 100 * 1000000
local batch_ns = 8 * 1000000

---@alias obsidian.progress.Result "success"|"failed"|"cancel"

---@class obsidian.progress.Opts
---@field on_cancel? fun()
---@field delay_ms? integer Suppress short background tasks.

---@class obsidian.progress.Task
---@field title string
---@field id? integer|string
---@field last_update? integer
---@field finished? boolean
---@field cancel_autocmd? integer
---@field delayed? boolean
local Task = {}
Task.__index = Task

---@param task obsidian.progress.Task
---@param status "running"|obsidian.progress.Result
---@param message string
---@param percent? integer
local function emit(task, status, message, percent)
  if task.finished then
    return
  end
  if vim.in_fast_event() then
    vim.schedule(function()
      emit(task, status, message, percent)
    end)
    return
  end
  if status ~= "running" then
    task.finished = true
    if task.cancel_autocmd then
      vim.api.nvim_del_autocmd(task.cancel_autocmd)
    end
  end
  if task.delayed then
    return
  end
  local id = vim.api.nvim_echo({ { message } }, false, {
    kind = "progress",
    source = "obsidian.nvim",
    title = task.title,
    id = task.id,
    status = status,
    percent = percent,
  })
  if id ~= -1 then
    task.id = id
  end
end

---Start on the main thread. For cancellable work, stop the underlying job when
---another UI sends a Progress cancellation for this message ID.
---@param title string
---@param message string
---@param opts? obsidian.progress.Opts
---@return obsidian.progress.Task
function M.start(title, message, opts)
  opts = opts or {}
  local task = setmetatable({ title = title }, Task)
  if opts.delay_ms then
    task.delayed = true
    vim.defer_fn(function()
      task.delayed = false
      emit(task, "running", message)
    end, opts.delay_ms)
  else
    emit(task, "running", message)
  end
  local on_cancel = opts.on_cancel
  if on_cancel then
    task.cancel_autocmd = vim.api.nvim_create_autocmd("Progress", {
      callback = function(ev)
        if ev.data and ev.data.status == "cancel" and task.id and ev.data.id == task.id then
          -- The requester already emitted the terminal message.
          task.finished = true
          on_cancel()
          return true
        end
      end,
    })
  end
  return task
end

---Omit the counts while the amount of work is unknown.
---@param message string
---@param done? integer
---@param total? integer
function Task:update(message, done, total)
  local now = vim.uv.hrtime()
  if self.finished or self.delayed or (self.last_update and now - self.last_update < interval_ns) then
    return
  end
  self.last_update = now
  -- vim.ui.progress_status() removes a task at 100%, even if still running.
  local percent = done and total and total > 0 and math.max(0, math.min(99, math.floor(100 * done / total))) or nil
  emit(self, "running", message, percent)
end

---Visit a known set in bounded batches inside obsidian.async.run(). A timer,
---unlike chained vim.schedule() calls, lets the TUI redraw and process input.
---@async
---@generic T
---@param items T[]
---@param unit string? Omit for cleanup batches that should not restart the counter.
---@param visit fun(item: T)
function Task:each(items, unit, visit)
  local deadline = vim.uv.hrtime() + batch_ns
  for i, item in ipairs(items) do
    if self.finished then
      return
    end
    visit(item)
    if i < #items and (i % 50 == 0 or vim.uv.hrtime() >= deadline) then
      if unit then
        self:update(("%d / %d %s"):format(i, #items, unit), i, #items)
      end
      async.await(1, vim.defer_fn, nil, 1)
      deadline = vim.uv.hrtime() + batch_ns
    end
  end
end

---@param status obsidian.progress.Result
---@param message string
function Task:finish(status, message)
  emit(self, status, message, status == "success" and 100 or nil)
end

---Scope the busy indicator to a synchronous mutation, not the preceding search.
---Each nested operation owns one increment, including on errors.
---@param bufnrs integer[]
---@param fn fun()
function M.with_busy(bufnrs, fn)
  local held = {}
  local ok, err = xpcall(function()
    for _, buf in ipairs(bufnrs) do
      local bufnr = buf == 0 and vim.api.nvim_get_current_buf() or buf
      if not held[bufnr] and vim.api.nvim_buf_is_loaded(bufnr) then
        vim.bo[bufnr].busy = vim.bo[bufnr].busy + 1
        held[bufnr] = true
      end
    end
    fn()
  end, debug.traceback)
  for bufnr in pairs(held) do
    if vim.api.nvim_buf_is_valid(bufnr) then
      vim.bo[bufnr].busy = math.max(0, vim.bo[bufnr].busy - 1)
    end
  end
  if not ok then
    error(err, 0)
  end
end

return M
