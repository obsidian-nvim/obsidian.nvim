local eq = MiniTest.expect.equality
local h = dofile "tests/helpers.lua"

local T, child = h.child_vault {
  pre_case = [[
    progress = require "obsidian.progress"
    vim.ui.progress_status() -- Activate Neovim's lazy Progress listener.
    events = {}
    vim.api.nvim_create_autocmd("Progress", {
      pattern = "obsidian.nvim",
      callback = function(ev)
        table.insert(events, ev.data)
      end,
    })
  ]],
}

T["updates reuse IDs, throttle bursts and always finish"] = function()
  child.lua [[
    local task = progress.start("Check", "Discovering")
    task:update("Checking", 1, 4)
    task:update("Checking", 2, 4)
    active = vim.ui.progress_status()
    task:finish("success", "Done")
    task:finish("failed", "Duplicate")
    task:update("Late", 3, 4)
  ]]
  local events = child.lua_get "events"
  eq(3, #events)
  eq("running", events[1].status)
  eq(0, events[1].percent or 0)
  eq(events[1].id, events[2].id)
  eq(events[1].id, events[3].id)
  eq(25, events[2].percent)
  eq(true, child.lua_get [[active ~= ""]])
  eq("success", events[3].status)
  eq(100, events[3].percent)
  eq("", child.lua_get "vim.ui.progress_status()")
end

T["overlapping operations remain independent until failure or cancellation"] = function()
  child.lua [[
    local a = progress.start("First", "Discovering")
    local b = progress.start("Second", "Discovering")
    a:finish("failed", "Failed")
    b:update("Saving", 3, 3)
    active = vim.ui.progress_status()
    b:finish("cancel", "Cancelled")
  ]]
  local events = child.lua_get "events"
  eq(true, events[1].id ~= events[2].id)
  eq("failed", events[3].status)
  eq(99, events[4].percent)
  eq(true, child.lua_get [[active ~= ""]])
  eq("cancel", events[5].status)
  eq("", child.lua_get "vim.ui.progress_status()")
end

T["delayed tasks never flash if finished before the timer fires"] = function()
  child.lua [[
    local short = progress.start("Short", "Scanning", { delay_ms = 1 })
    short:update("Reading", 1, 2)
    short:finish("success", "Done")
    long = progress.start("Long", "Scanning", { delay_ms = 1 })
  ]]
  h.child_wait(child, "return #events > 0", { desc = "delayed progress" })
  eq(1, child.lua_get "#events")
  eq("Long", child.lua_get "events[1].title")
  child.lua [[long:finish("success", "Done")]]
  eq("", child.lua_get "vim.ui.progress_status()")
end

T["fast event updates and completion run on the main thread"] = function()
  child.lua [[
    local task = progress.start("Download", "Starting")
    vim.uv.fs_stat(tostring(Obsidian.dir), function()
      task:update("Downloading", 1, 2)
      task:finish("success", "Done")
    end)
  ]]
  h.child_wait(child, "return #events == 3", { desc = "scheduled progress events" })
  eq(50, child.lua_get "events[2].percent")
  eq("", child.lua_get "vim.ui.progress_status()")
end

T["busy restores nested, pre-existing and deleted buffers on error"] = function()
  local values = child.lua [[
    local other = vim.api.nvim_create_buf(false, true)
    vim.bo.busy = 3
    local seen = {}
    local ok, err = pcall(progress.with_busy, { 0, 0, other }, function()
      table.insert(seen, vim.bo.busy)
      table.insert(seen, vim.bo[other].busy)
      progress.with_busy({ 0 }, function()
        table.insert(seen, vim.bo.busy)
      end)
      table.insert(seen, vim.bo.busy)
      vim.api.nvim_buf_delete(other, { force = true })
      error("edit failed")
    end)
    assert(not ok and err:find("edit failed"))
    table.insert(seen, vim.bo.busy)
    return seen
  ]]
  eq({ 4, 1, 5, 4, 3 }, values)
end

return T
