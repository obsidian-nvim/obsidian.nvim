local eq = MiniTest.expect.equality
local h = dofile "tests/helpers.lua"

local T, child = h.child_vault()

T["refreshes backlinks only for changes in other files"] = function()
  child.lua [[
    local path = vim.fs.joinpath(tostring(Obsidian.dir), "current.md")
    vim.fn.writefile({ "# Current" }, path)
    vim.cmd("edit " .. vim.fn.fnameescape(path))

    local original_schedule = vim.schedule
    vim.schedule = function(fn)
      fn()
    end

    local Note = require "obsidian.note"
    local original_from_buffer = Note.from_buffer
    local cache = require "obsidian.cache"
    local original_is_enabled = cache.is_enabled
    cache.is_enabled = function() return false end
    local calls = {}
    Note.from_buffer = function(buf)
      local note = original_from_buffer(buf)
      calls[#calls + 1] = false
      note.backlinks_async = function(_, _, callback)
        calls[#calls] = true
        callback({ {}, {}, {} })
      end
      return note
    end

    require("obsidian.footer").start(0)
    vim.api.nvim_exec_autocmds("TextChanged", { buffer = 0 })

    local watchfiles = require "obsidian.lsp.watchfiles"
    watchfiles.handle { {
      path = path,
      type = vim.lsp.protocol.FileChangeType.Changed,
    } }
    _G.calls_after_current_file = #calls

    watchfiles.handle { {
      path = vim.fs.joinpath(tostring(Obsidian.dir), "other.md"),
      type = vim.lsp.protocol.FileChangeType.Changed,
    } }

    _G.initial_update_backlinks = calls[1]
    _G.text_update_backlinks = calls[2]
    _G.external_update_backlinks = calls[3]
    _G.footer_update_interval = vim.g.obsidian_footer_update_interval
    Note.from_buffer = original_from_buffer
    cache.is_enabled = original_is_enabled
    vim.schedule = original_schedule
  ]]

  eq(true, child.lua_get "initial_update_backlinks")
  eq(false, child.lua_get "text_update_backlinks")
  eq(2, child.lua_get "calls_after_current_file")
  eq(true, child.lua_get "external_update_backlinks")
  eq(vim.NIL, child.lua_get "footer_update_interval")
end

T["does not refresh backlinks for non-note or hidden file events"] = function()
  child.lua [[
    local path = vim.fs.joinpath(tostring(Obsidian.dir), "current.md")
    vim.fn.writefile({ "# Current" }, path)
    vim.cmd("edit " .. vim.fn.fnameescape(path))

    local original_schedule = vim.schedule
    vim.schedule = function(fn)
      fn()
    end

    local Note = require "obsidian.note"
    local original_from_buffer = Note.from_buffer
    local cache = require "obsidian.cache"
    local original_is_enabled = cache.is_enabled
    cache.is_enabled = function() return false end
    local calls = {}
    Note.from_buffer = function(buf)
      local note = original_from_buffer(buf)
      calls[#calls + 1] = false
      note.backlinks_async = function(_, _, callback)
        calls[#calls] = true
        callback({ {}, {}, {} })
      end
      return note
    end

    require("obsidian.footer").start(0)

    local watchfiles = require "obsidian.lsp.watchfiles"
    local function fire(p)
      watchfiles.handle { {
        path = p,
        type = vim.lsp.protocol.FileChangeType.Changed,
      } }
    end

    fire(vim.fs.joinpath(tostring(Obsidian.dir), "image.png"))
    _G.calls_after_png = #calls
    fire(vim.fs.joinpath(tostring(Obsidian.dir), ".conform.123.current.md"))
    _G.calls_after_hidden = #calls
    fire(vim.fs.joinpath(tostring(Obsidian.dir), "other.md"))
    _G.calls_after_note = #calls
    _G.note_update_backlinks = calls[#calls]
    watchfiles.handle { {
      old_path = vim.fs.joinpath(tostring(Obsidian.dir), "old.md"),
      new_path = vim.fs.joinpath(tostring(Obsidian.dir), "new.md"),
      type = vim.lsp.protocol.FileChangeType.Changed,
    } }
    _G.calls_after_rename = #calls
    _G.rename_update_backlinks = calls[#calls]

    Note.from_buffer = original_from_buffer
    cache.is_enabled = original_is_enabled
    vim.schedule = original_schedule
  ]]

  eq(1, child.lua_get "calls_after_png")
  eq(1, child.lua_get "calls_after_hidden")
  eq(2, child.lua_get "calls_after_note")
  eq(true, child.lua_get "note_update_backlinks")
  eq(3, child.lua_get "calls_after_rename")
  eq(true, child.lua_get "rename_update_backlinks")
end

T["event filter ignores hidden components above the workspace root"] = function()
  child.lua [[
    local Path = require "obsidian.path"
    -- A workspace root under a dot-prefixed directory, derived from the test
    -- vault's (existing) parent so that path resolution behaves the same on
    -- every platform.
    local root = Path.new(vim.fs.joinpath(vim.fs.dirname(tostring(Obsidian.dir)), ".vaults", "main")):resolve()
    local ws = { root = root, name = "main" }
    local affects = require("obsidian.footer")._event_affects_backlinks

    _G.note_in_dotdir_vault = affects({ path = vim.fs.joinpath(tostring(root), "note.md") }, ws)
    _G.hidden_file_in_vault = affects({ path = vim.fs.joinpath(tostring(root), ".conform.1.note.md") }, ws)
    _G.hidden_dir_in_vault = affects({ path = vim.fs.joinpath(tostring(root), ".trash", "note.md") }, ws)
    _G.non_note_in_vault = affects({ path = vim.fs.joinpath(tostring(root), "image.png") }, ws)
    _G.outside_workspace =
      affects({ path = vim.fs.joinpath(vim.fs.dirname(tostring(Obsidian.dir)), "elsewhere", "note.md") }, ws)
  ]]

  eq(true, child.lua_get "note_in_dotdir_vault")
  eq(false, child.lua_get "hidden_file_in_vault")
  eq(false, child.lua_get "hidden_dir_in_vault")
  eq(false, child.lua_get "non_note_in_vault")
  eq(false, child.lua_get "outside_workspace")
end

T["does not compute backlinks when no display format uses them"] = function()
  child.lua [[
    local path = vim.fs.joinpath(tostring(Obsidian.dir), "current.md")
    vim.fn.writefile({ "# Current" }, path)
    vim.cmd("edit " .. vim.fn.fnameescape(path))
    Obsidian.opts.footer.format = "{{words}} words"
    Obsidian.opts.statusline.enabled = false

    local original_schedule = vim.schedule
    vim.schedule = function(fn)
      fn()
    end

    local Note = require "obsidian.note"
    local original_from_buffer = Note.from_buffer
    local calls, searches = 0, 0
    Note.from_buffer = function(buf)
      calls = calls + 1
      local note = original_from_buffer(buf)
      note.backlinks_async = function() searches = searches + 1 end
      return note
    end

    require("obsidian.footer").start(0)
    require("obsidian.lsp.watchfiles").handle { {
      path = vim.fs.joinpath(tostring(Obsidian.dir), "other.md"),
      type = vim.lsp.protocol.FileChangeType.Changed,
    } }

    _G.call_count = calls
    _G.search_count = searches
    _G.status = vim.b.obsidian_status
    Note.from_buffer = original_from_buffer
    vim.schedule = original_schedule
  ]]

  eq(1, child.lua_get "call_count")
  eq(0, child.lua_get "search_count")
  eq("2 words", child.lua_get "status")
end

T["uses cached backlinks and retains them on text updates"] = function()
  child.lua [[
    local path = vim.fs.joinpath(tostring(Obsidian.dir), "current.md")
    vim.fn.writefile({ "# Current" }, path)
    vim.cmd("edit " .. vim.fn.fnameescape(path))
    Obsidian.opts.footer.format = "{{words}} words, {{backlinks}} backlinks"
    Obsidian.opts.statusline.enabled = false

    local original_schedule = vim.schedule
    vim.schedule = function(fn) fn() end
    local Note = require "obsidian.note"
    local original_backlinks = Note.backlinks_async
    Note.backlinks_async = function() error("unexpected backlink search") end
    local cache = require "obsidian.cache"
    local is_enabled, is_ready, when_ready, backlink_count =
      cache.is_enabled, cache.is_ready, cache.when_ready, cache.notes.backlink_count
    local source = require "obsidian._source"
    local original_rows = source.rows
    local rows = {}
    source.rows = function(dir)
      assert(tostring(dir) == tostring(Obsidian.dir))
      return rows
    end
    local ready_callback
    local count_calls = 0
    cache.is_enabled = function() return true end
    cache.is_ready = function() return false end
    cache.when_ready = function(callback) ready_callback = callback end
    cache.notes.backlink_count = function(note, actual_rows)
      assert(tostring(note.path) == path and actual_rows == rows)
      count_calls = count_calls + 1
      return 3
    end

    require("obsidian.footer").start(0)
    assert(ready_callback)
    ready_callback()
    _G.initial_status = vim.b.obsidian_status
    vim.api.nvim_exec_autocmds("TextChanged", { buffer = 0 })
    _G.text_status = vim.b.obsidian_status
    cache.is_ready = function() return true end
    require("obsidian.lsp.watchfiles").handle { {
      path = vim.fs.joinpath(tostring(Obsidian.dir), "other.md"),
      type = vim.lsp.protocol.FileChangeType.Changed,
    } }
    _G.ready_status = vim.b.obsidian_status
    _G.count_calls = count_calls

    cache.is_enabled, cache.is_ready, cache.when_ready, cache.notes.backlink_count =
      is_enabled, is_ready, when_ready, backlink_count
    source.rows = original_rows
    Note.backlinks_async = original_backlinks
    vim.schedule = original_schedule
  ]]

  eq("2 words, 3 backlinks", child.lua_get "initial_status")
  eq("2 words, 3 backlinks", child.lua_get "text_status")
  eq("2 words, 3 backlinks", child.lua_get "ready_status")
  eq(2, child.lua_get "count_calls")
end

T["counts words in the attached buffer"] = function()
  child.lua [[
    local path = vim.fs.joinpath(tostring(Obsidian.dir), "background.md")
    vim.fn.writefile({ "one two three" }, path)
    vim.cmd("edit " .. vim.fn.fnameescape(path))
    local buf = vim.api.nvim_get_current_buf()
    Obsidian.opts.footer.format = "{{words}} words"
    Obsidian.opts.statusline.enabled = false
    vim.cmd("enew")
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "different" })
    local original_schedule = vim.schedule
    vim.schedule = function(fn) fn() end
    require("obsidian.footer").start(buf)
    _G.background_status = vim.b[buf].obsidian_status
    vim.schedule = original_schedule
  ]]

  eq("3 words", child.lua_get "background_status")
end

return T
