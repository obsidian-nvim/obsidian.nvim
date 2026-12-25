local h = dofile "tests/helpers.lua"
local eq = MiniTest.expect.equality

local T, child = h.child_vault {
  pre_case = [[
    cache = require "obsidian.cache"
    vault = tostring(Obsidian.dir)
    opts = { enabled = true, backend = "scan-test" }
    store = require("obsidian.cache.memory_backend").open({ vault = vault })
    cache.register(opts.backend, { open = function() return store end })
    events = {}
    vim.ui.progress_status()
    vim.api.nvim_create_autocmd("Progress", {
      pattern = "obsidian.nvim",
      callback = function(ev) table.insert(events, ev.data) end,
    })
    function write_notes(n, text)
      for i = 1, n do
        vim.fn.writefile({ text }, vim.fs.joinpath(vault, i .. ".md"))
      end
    end
  ]],
}

T["initial scan keeps cache filters and publishes after watcher reconciliation"] = function()
  h.child_mock_vault_contents(child, {
    [".git/a.md"] = "internal",
    [".custom/a.md"] = "internal",
    [".hidden/a.md"] = "hidden",
    [".gitignore"] = "ignored.md",
    ["ignored.md"] = "gitignored",
    ["image.png"] = "attachment",
  })
  child.lua [[
    Obsidian.opts.sync.config_dir = ".custom"
    write_notes(120, "#old")
    local stale = vim.fs.joinpath(vault, "stale.md")
    local late = vim.fs.joinpath(vault, "late.md")
    store:put(stale, { kind = "note" })
    store:put(late, { kind = "note" })
    local notes = require "obsidian.cache.note"
    local build = notes.build
    local n = 0
    notes.build = function(path)
      n = n + 1
      if n == 1 then
        vim.schedule(function()
          yielded = n < 122 and not cache.is_ready() and cache.notes.count() == 0
          staged = store:get(path) == nil and vim.bo.busy == 0
          vim.fn.writefile({ "#changed" }, path)
          vim.fn.writefile({ "#late" }, late)
          require("obsidian.lsp.watchfiles").handle {
            { type = "changed", path = path }, { type = "created", path = late },
          }
          changed = path
        end)
      end
      return build(path)
    end
    cache.setup(opts)
    cache.when_ready(function()
      result = {
        yielded, staged, cache.notes.count(), cache.attachments.count(), store:get(stale) == nil,
        cache.notes.get(changed).tags, cache.notes.get(late).tags,
      }
    end)
  ]]
  h.child_wait(child, "return result ~= nil", { desc = "initial scan and watcher changes" })
  eq({ true, true, 123, 1, true, { "changed" }, { "late" } }, child.lua_get "result")
end

T["slow startup reports progress and shutdown cancels discovery"] = function()
  child.lua [[
    require("obsidian.fs").find_files_async = function()
      return function() stopped = true end
    end
    cache.setup(opts)
    cache.when_ready(function() delivered = true end)
  ]]
  h.child_wait(child, "return #events == 1", { desc = "delayed startup progress" })
  child.lua [[cache.shutdown()]]
  eq(true, child.lua_get "stopped and not delivered")
  eq("Indexing vault", child.lua_get "events[1].title")
  eq("cancel", child.lua_get "events[2].status")
  eq("", child.lua_get "vim.ui.progress_status()")
end

T["rebuild keeps the previous index visible and reports completion after flushing"] = function()
  child.lua [[
    write_notes(105, "#old")
    cache.setup(opts)
  ]]
  h.child_wait(child, "return cache.is_ready()", { desc = "original index" })
  child.lua [[
    write_notes(105, "#new")
    events = {}
    local path = vim.fs.joinpath(vault, "1.md")
    local flushes = 0
    store.flush = function()
      flushes = flushes + 1
      flushed = cache.notes.get(path).tags
    end
    vim.api.nvim_create_autocmd("Progress", {
      pattern = "obsidian.nvim",
      callback = function(ev)
        if ev.data.status == "running" and ev.data.percent and ev.data.percent > 0 then
          old = cache.notes.get(path).tags
        elseif ev.data.status == "success" then
          completed = { flushes, cache.notes.get(path).tags }
        end
      end,
    })
    require("obsidian.log").info = function(fmt, ...) summary = fmt:format(...) end
    vim.cmd "Obsidian rebuild_cache"
  ]]
  h.child_wait(child, "return summary ~= nil", { desc = "rebuild summary" })
  eq({ "old" }, child.lua_get "old")
  eq({ "new" }, child.lua_get "flushed")
  eq({ 1, { "new" } }, child.lua_get "completed")
  eq("Rebuilt cache: 105 files scanned (105 notes, 0 attachments)", child.lua_get "summary")
  eq("", child.lua_get "vim.ui.progress_status()")
end

T["rebuild progress and log explain the same mixed-vault total"] = function()
  h.child_mock_vault_contents(child, { ["note.md"] = "# Note", ["image.png"] = "image" })
  child.lua [[
    cache.setup(opts)
    require("obsidian.log").info = function(fmt, ...) summary = fmt:format(...) end
    vim.cmd "Obsidian rebuild_cache"
  ]]
  h.child_wait(child, "return summary ~= nil", { desc = "mixed vault rebuild" })
  local message = "2 files scanned (1 note, 1 attachment)"
  eq({ message, "Rebuilt cache: " .. message }, child.lua_get "{events[#events].text[1], summary}")
end

T["check and rebuild count the same notes without dropping extra metadata"] = function()
  h.child_mock_vault_contents(child, {
    ["note.md"] = "note",
    ["templates/t.md"] = "template",
    [".hidden/note.md"] = "hidden",
    [".gitignore"] = "ignored.md",
    ["ignored.md"] = "ignored",
    ["a/b/c/d/e/f/g/h/i/j/k/l/note.md"] = "deep note",
    ["config/internal.md"] = "internal",
    ["image.png"] = "image",
  })
  child.lua [[
    Obsidian.opts.sync.config_dir = "config"
    cache.setup(opts)
    require("obsidian.log").set_level(vim.log.levels.INFO)
    vim.notify = function(msg)
      if msg:match("^Checked") then checked = msg:match("^Checked %d+ notes") end
      if msg:match("^Rebuilt cache:") then rebuilt = msg end
    end
    vim.cmd "Obsidian check"
    vim.cmd "Obsidian rebuild_cache"
  ]]
  h.child_wait(child, "return checked and rebuilt", { desc = "both vault summaries" })
  eq("Checked 2 notes", child.lua_get "checked")
  eq("Rebuilt cache: 6 files scanned (2 notes, 1 attachment, 3 excluded from check)", child.lua_get "rebuilt")
  eq(5, child.lua_get "cache.notes.count()")
end

T["skipped files are not masked by live writes outside the scan"] = function()
  child.lua [[
    write_notes(1, "#note")
    cache.setup(opts)
    require("obsidian.cache.note").build = function()
      cache.notes.upsert({ path = vim.fs.joinpath(vault, "late.md") })
      return nil
    end
    require("obsidian.log").info = function(fmt, ...) summary = fmt:format(...) end
    vim.cmd "Obsidian rebuild_cache"
  ]]
  h.child_wait(child, "return summary ~= nil", { desc = "skipped note summary" })
  eq(1, child.lua_get "cache.notes.count()")
  local message = "1 file scanned (1 note, 0 attachments); 1 skipped"
  eq({ message, "Rebuilt cache: " .. message }, child.lua_get "{events[#events].text[1], summary}")
end

T["a replacement rebuild cancels pending work and releases startup waiters once"] = function()
  child.lua [[
    write_notes(1, "#now")
    cache.setup(opts)
    delivered = 0
    cache.when_ready(function() delivered = delivered + 1 end)
    cache.notes.reindex_async(function() obsolete = true end)
    cache.notes.reindex_async(function()
      result = { delivered, cache.notes.count(), not obsolete }
    end)
    ready_before_yield = cache.is_ready()
  ]]
  h.child_wait(child, "return result ~= nil", { desc = "replacement rebuild" })
  eq(false, child.lua_get "ready_before_yield")
  eq({ 1, 1, true }, child.lua_get "result")
  eq("cancel", child.lua_get "events[2].status")
  eq("success", child.lua_get "events[#events].status")
  eq("", child.lua_get "vim.ui.progress_status()")
end

T["switching stores mid-batch abandons the old scan and its waiters"] = function()
  child.lua [[
    write_notes(101, "#old")
    local next_vault = vim.fs.joinpath(vault, "nested")
    vim.fn.mkdir(next_vault)
    local path = vim.fs.joinpath(next_vault, "new.md")
    vim.fn.writefile({ "#new" }, path)
    local note = require "obsidian.cache.note"
    local build = note.build
    note.build = function(file)
      note.build = build
      vim.schedule(function()
        cache.setup({ enabled = true, backend = "memory" }, next_vault)
        cache.when_ready(function()
          result = { cache.notes.count(), cache.notes.get(path).tags, not obsolete }
        end)
      end)
      return build(file)
    end
    cache.setup(opts)
    cache.when_ready(function() obsolete = true end)
  ]]
  h.child_wait(child, "return result ~= nil", { desc = "replacement cache" })
  eq({ 1, { "new" }, true }, child.lua_get "result")
  eq("", child.lua_get "vim.ui.progress_status()")
end

T["failed indexing discards staged changes and does not report success"] = function()
  child.lua [[
    write_notes(3, "#old")
    cache.setup(opts)
  ]]
  h.child_wait(child, "return cache.is_ready()", { desc = "original index" })
  child.lua [[
    write_notes(3, "#new")
    local note = require "obsidian.cache.note"
    local build = note.build
    note.build = function(path)
      if first then error("broken parser") end
      first = path
      return build(path)
    end
    require("obsidian.log").err = function(fmt, ...) failure = fmt:format(...) end
    cache.notes.reindex_async(function() success = true end)
  ]]
  h.child_wait(child, "return failure ~= nil", { desc = "failed scan" })
  eq(true, child.lua_get [[not success and failure:find("broken parser") ~= nil]])
  eq({ "old" }, child.lua_get "cache.notes.get(first).tags")
  eq("failed", child.lua_get "events[#events].status")
  eq("", child.lua_get "vim.ui.progress_status()")
end

T["failed flush terminates progress without logging a successful rebuild"] = function()
  child.lua [[
    cache.setup(opts)
  ]]
  h.child_wait(child, "return cache.is_ready()", { desc = "empty index" })
  child.lua [[
    write_notes(1, "#one")
    store.flush = function() error("write failed") end
    local log = require "obsidian.log"
    log.err = function(fmt, ...) failure = fmt:format(...) end
    log.info = function() success = true end
    vim.cmd "Obsidian rebuild_cache"
  ]]
  h.child_wait(child, "return failure ~= nil", { desc = "failed cache flush" })
  eq(true, child.lua_get [[not success and failure:find("write failed") ~= nil]])
  eq("failed", child.lua_get "events[#events].status")
  eq("", child.lua_get "vim.ui.progress_status()")
end

return T
