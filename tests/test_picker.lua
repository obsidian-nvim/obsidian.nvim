local new_set, eq, has_error = MiniTest.new_set, MiniTest.expect.equality, MiniTest.expect.error

local T = new_set {
  hooks = {
    post_case = function()
      pcall(function()
        require("obsidian.cache").shutdown()
      end)
      if Obsidian and Obsidian.dir then
        vim.fn.delete(tostring(Obsidian.dir), "rf")
      end
      Obsidian = nil
      require("obsidian.lsp.watchfiles").reset_handlers()
    end,
  },
}

local picker = require "obsidian.picker"
local api = require "obsidian.api"
local Path = require "obsidian.path"
local helpers = require "tests.helpers"

local function with_picker_stubs(stubs, fn)
  local original_module = package.loaded["telescope"]
  local original_preload = package.preload["telescope"]
  local original_default = package.loaded["obsidian.picker.default"]
  local original_telescope = package.loaded["obsidian.picker.telescope"]

  if not stubs.keep_module then
    package.loaded["telescope"] = nil
    package.preload["telescope"] = stubs.module
  end
  package.loaded["obsidian.picker.default"] = stubs.default
  package.loaded["obsidian.picker.telescope"] = stubs.telescope

  local ok, err = pcall(fn)

  package.loaded["telescope"] = original_module
  package.preload["telescope"] = original_preload
  package.loaded["obsidian.picker.default"] = original_default
  package.loaded["obsidian.picker.telescope"] = original_telescope
  picker.get(false)

  if not ok then
    error(err, 0)
  end
end

T["get defers configured picker availability check until first picker call"] = function()
  local calls = 0
  local invoked = 0

  with_picker_stubs({
    default = {
      select = function()
        invoked = invoked + 1
        return "default"
      end,
    },
    module = function()
      calls = calls + 1
      error "not available"
    end,
  }, function()
    picker.get "telescope.nvim"
    eq(0, calls)

    eq("default", picker.pick {})
    eq(1, calls)
    eq(1, invoked)

    eq("default", picker.pick {})
    eq(1, calls)
    eq(2, invoked)
  end)
end

T["get lazy-resolves select when it is the first picker call"] = function()
  local calls = 0
  local invoked = 0

  with_picker_stubs({
    default = {
      select = function()
        invoked = invoked + 1
        return "default"
      end,
    },
    module = function()
      calls = calls + 1
      error "not available"
    end,
  }, function()
    picker.get "telescope.nvim"
    eq(0, calls)

    eq("default", picker.select {})
    eq(1, calls)
    eq(1, invoked)
  end)
end

T["get uses configured picker if it becomes available before first picker call"] = function()
  local available = false
  local calls = 0
  local invoked = 0

  with_picker_stubs({
    telescope = {
      select = function()
        invoked = invoked + 1
        return "telescope"
      end,
    },
    module = function()
      calls = calls + 1
      if available then
        return {}
      end
      error "not available"
    end,
  }, function()
    picker.get "telescope.nvim"
    eq(0, calls)

    available = true
    eq("telescope", picker.pick {})
    eq(1, calls)
    eq(1, invoked)

    available = false
    eq("telescope", picker.pick {})
    eq(1, calls)
    eq(2, invoked)
  end)
end

T["get loads lazy-loaded configured picker when not yet on runtimepath"] = function()
  local loaded = 0
  local invoked = 0
  local original_preload = package.preload["telescope"]
  local original_loaded = package.loaded["telescope"]

  package.preload["telescope"] = function()
    loaded = loaded + 1
    return {}
  end
  package.loaded["telescope"] = nil

  local ok, err = pcall(with_picker_stubs, {
    telescope = {
      select = function()
        invoked = invoked + 1
        return "telescope"
      end,
    },
    default = {
      select = function()
        return "default"
      end,
    },
    keep_module = true,
  }, function()
    picker.get "telescope.nvim"
    eq(0, loaded)

    eq("telescope", picker.pick {})
    eq(1, loaded)
    eq(1, invoked)
  end)

  package.preload["telescope"] = original_preload
  package.loaded["telescope"] = original_loaded

  if not ok then
    error(err, 0)
  end
end

T["get auto-detects lazy-loaded picker when not yet on runtimepath"] = function()
  local loaded = 0
  local invoked = 0
  local original_preload = package.preload["telescope"]
  local original_loaded = package.loaded["telescope"]

  package.preload["telescope"] = function()
    loaded = loaded + 1
    return {}
  end
  package.loaded["telescope"] = nil

  local ok, err = pcall(with_picker_stubs, {
    telescope = {
      select = function()
        invoked = invoked + 1
        return "telescope"
      end,
    },
    default = {
      select = function()
        return "default"
      end,
    },
    keep_module = true,
  }, function()
    picker.get()
    eq(0, loaded)

    eq("telescope", picker.select {})
    eq(1, loaded)
    eq(1, invoked)
  end)

  package.preload["telescope"] = original_preload
  package.loaded["telescope"] = original_loaded

  if not ok then
    error(err, 0)
  end
end

T["pick_note raises a removal error"] = function()
  has_error(function()
    picker.pick_note()
  end, "picker.pick_note has been removed; use picker.select instead")
end

T["pick passes every selection to the default note opener"] = function()
  local original_select = picker.select
  local picker_util = require "obsidian.picker.util"
  local original_open_notes = picker_util.open_notes
  local first = "/vault/one.md"
  local second = { filename = "/vault/two.md" }
  local opened

  local ok, err = pcall(function()
    picker.select = function(_, _, on_choice)
      on_choice { first, second }
    end
    picker_util.open_notes = function(entries)
      opened = entries
    end

    picker.pick({ first, second }, { allow_multiple = true })
  end)

  picker.select = original_select
  picker_util.open_notes = original_open_notes
  if not ok then
    error(err)
  end

  eq({ first, second }, opened)
end

T["pick preserves varargs for custom multiple-selection callbacks"] = function()
  local original_select = picker.select
  local first = { filename = "/vault/one.md" }
  local second = { filename = "/vault/two.md" }
  local choices

  local ok, err = pcall(function()
    picker.select = function(_, _, on_choice)
      on_choice { first, second }
    end

    picker.pick({ first, second }, {
      allow_multiple = true,
      callback = function(...)
        choices = { ... }
      end,
    })
  end)

  picker.select = original_select
  if not ok then
    error(err)
  end

  eq({ first, second }, choices)
end

T["open_notes opens a single result directly"] = function()
  local picker_util = require "obsidian.picker.util"
  local original_open_note = api.open_note
  local entry = { filename = "/vault/one.md", lnum = 2 }
  local opened

  api.open_note = function(value)
    opened = value
  end
  picker_util.open_notes { entry }
  api.open_note = original_open_note

  eq(entry, opened)
end

T["open_notes sends multiple results to quickfix"] = function()
  local picker_util = require "obsidian.picker.util"
  picker_util.open_notes {
    { filename = "/vault/one.md", lnum = 2, col = 3 },
    { filename = "/vault/one.md", lnum = 4, col = 5 },
  }

  local items = vim.fn.getqflist()
  eq(2, #items)
  eq(vim.fs.normalize "/vault/one.md", vim.fs.normalize(vim.fn.bufname(items[1].bufnr)))
  eq(2, items[1].lnum)
  eq(3, items[1].col)
  eq(vim.fs.normalize "/vault/one.md", vim.fs.normalize(vim.fn.bufname(items[2].bufnr)))
  eq(4, items[2].lnum)
  eq(5, items[2].col)
  vim.cmd "cclose"
end

T["note and tag mappings accept string values"] = function()
  local mappings = require "obsidian.picker.mappings"
  local Note = require "obsidian.note"
  local ui = require "obsidian.ui"
  local original_from_file = Note.from_file
  local original_fs_stat = vim.uv.fs_stat
  local original_put = vim.api.nvim_put
  local original_update = ui.update
  local inserted = {}

  local ok, err = pcall(function()
    vim.uv.fs_stat = function()
      return {}
    end
    Note.from_file = function(path)
      eq("/vault/note.md", path)
      return {
        format_link = function()
          return "[[note]]"
        end,
      }
    end
    vim.api.nvim_put = function(lines)
      inserted[#inserted + 1] = lines[1]
    end
    ui.update = function() end

    mappings.insert_link "/vault/note.md"
    mappings.insert_tag "project"
  end)

  Note.from_file = original_from_file
  vim.uv.fs_stat = original_fs_stat
  vim.api.nvim_put = original_put
  ui.update = original_update
  if not ok then
    error(err)
  end

  eq({ "[[note]]", "#project" }, inserted)
end

T["grep_notes supplies the backend command"] = function()
  local captured
  local dir = Path.temp { suffix = "-obsidian-picker" }
  dir:mkdir { parents = true }
  Obsidian = {
    dir = dir,
    opts = {
      picker = { note_mappings = {} },
      search = { sort_by = false, sort_reversed = false },
    },
  }

  with_picker_stubs({
    default = {
      grep = function(opts)
        captured = opts
      end,
    },
  }, function()
    picker.get(false)
    picker.grep_notes { dir = dir, query = "needle" }
  end)

  eq("needle", captured.query)
  eq("table", type(captured.cmd))
  eq(true, #captured.cmd > 0)
end

T["find_files presents filesystem paths without a shell command"] = function()
  local dir = Path.temp { suffix = "-obsidian-picker" }
  dir:mkdir { parents = true }
  helpers.write("# A", dir / "a.md")
  helpers.write("# B", dir / "b.md")
  helpers.write("text", dir / "other.txt")
  local resolved_dir = dir:resolve { strict = true }
  local expected_paths = { tostring(resolved_dir / "a.md"), tostring(resolved_dir / "b.md") }
  Obsidian = {
    dir = dir,
    opts = {
      file = { ignore_filters = {} },
      search = { sort_by = "path", sort_reversed = false },
    },
  }

  local picked_values
  local picked_opts
  local selected
  with_picker_stubs({
    telescope = {
      select = function(values, opts, on_choice)
        picked_values = values
        picked_opts = opts
        on_choice(values)
      end,
    },
    module = function()
      return {}
    end,
  }, function()
    picker.get "telescope.nvim"
    picker.find_files {
      dir = dir,
      query = "initial",
      callback = function(paths)
        selected = paths
      end,
    }

    vim.wait(1000, function()
      return selected ~= nil
    end)
  end)

  eq(
    expected_paths,
    vim.tbl_map(function(value)
      return value.filename
    end, picked_values)
  )
  eq(true, vim.endswith(picked_opts.format_item(picked_values[1]), "a.md"))
  eq(true, vim.endswith(picked_opts.format_item(picked_values[2]), "b.md"))
  eq("initial", picked_opts.query)
  eq(expected_paths, selected)
end

return T
