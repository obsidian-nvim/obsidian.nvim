local h = dofile "tests/helpers.lua"
local T, child = h.child_vault()
local eq = MiniTest.expect.equality

local function open_source(contents, extra)
  local files = h.mock_vault_contents(
    child.Obsidian.dir,
    vim.tbl_extend("force", {
      ["source.md"] = contents,
    }, extra or {})
  )
  child.cmd("edit " .. vim.fn.fnameescape(files["source.md"]))
  child.lua [[vim.b.obsidian_buffer = true]]
  return files
end

T["links the word under cursor to an existing note"] = function()
  local files = open_source("Open target now", { ["target.md"] = "# Target" })
  child.api.nvim_win_set_cursor(0, { 1, 7 })

  child.lua(([[
    require("obsidian.picker").find_notes = function(opts)
      opts.callback { %q }
    end
    require("obsidian.actions").link()
  ]]):format(files["target.md"]))

  eq("Open [[target]] now", child.api.nvim_get_current_line())
end

T["normal link ignores stale Visual marks"] = function()
  open_source "old target"
  child.type_keys("viw<Esc>", "w")
  child.lua [[
    require("obsidian.picker").find_notes = function(opts) _G.link_query = opts.query end
    vim.cmd "Obsidian link"
  ]]
  eq("target", child.lua_get "_G.link_query")
end

T["insert_link uses the originating note after the picker changes buffers"] = function()
  local files = h.mock_vault_contents(child.Obsidian.dir, { ["source/Here.md"] = "", ["Target.md"] = "# Target" })
  child.cmd("edit " .. vim.fn.fnameescape(files["source/Here.md"]))
  local source = child.api.nvim_get_current_buf()
  child.lua(([=[
    Obsidian.opts.link.format = "relative"
    require("obsidian.picker").find_files = function(opts)
      vim.cmd "enew"
      opts.callback { %q }
    end
    require("obsidian.actions").insert_link()
  ]=]):format(files["Target.md"]))
  eq({ "[[../Target|Target]]" }, child.api.nvim_buf_get_lines(source, 0, -1, false))
  eq("", child.api.nvim_get_current_line())
end

T["creates and links a note from the word under cursor"] = function()
  local files = open_source "Make Fresh now"
  child.api.nvim_buf_set_lines(0, -1, -1, false, { "unrelated draft" })
  child.api.nvim_win_set_cursor(0, { 1, 7 })

  child.lua [[require("obsidian.actions").link_new()]]

  eq(true, child.api.nvim_get_current_line():match "^Make %[%[%d+%-[A-Z]+|Fresh%]%] now$" ~= nil)
  eq(true, child.bo.modified)
  eq({ "Make Fresh now" }, h.read(files["source.md"]))
end

T["link accepts a suggestion under the cursor"] = function()
  open_source("Evergreen notes are useful", { ["Evergreen notes.md"] = "# Evergreen notes" })
  h.child_setup_cache(child)
  child.api.nvim_win_set_cursor(0, { 1, 2 })

  child.lua [[require("obsidian.actions").link_new()]]

  eq("[[Evergreen notes]] are useful", child.api.nvim_get_current_line())
end

T["escapes the alias pipe when linking inside a table row"] = function()
  open_source("| a | b |\n| - | - |\n| a target row | 1 |", { ["Target.md"] = "# Target" })
  h.child_setup_cache(child)
  child.api.nvim_win_set_cursor(0, { 3, 5 })

  child.lua [[require("obsidian.actions").link_new()]]

  eq([=[| a [[Target\|target]] row | 1 |]=], child.api.nvim_get_current_line())
end

T["escapes the alias pipe in a table without outer pipes"] = function()
  open_source("a | b\n- | -\na target row | 1", { ["Target.md"] = "# Target" })
  h.child_setup_cache(child)
  child.api.nvim_win_set_cursor(0, { 3, 3 })

  child.lua [[require("obsidian.actions").link_new()]]

  eq([=[a [[Target\|target]] row | 1]=], child.api.nvim_get_current_line())
end

T["keeps the alias pipe bare outside a table row"] = function()
  open_source("a target row", { ["Target.md"] = "# Target" })
  h.child_setup_cache(child)
  child.api.nvim_win_set_cursor(0, { 1, 3 })

  child.lua [[require("obsidian.actions").link_new()]]

  eq("a [[Target|target]] row", child.api.nvim_get_current_line())
end

T["link picker uses the full suggested text"] = function()
  local files = open_source("Evergreen notes are useful", { ["Evergreen notes.md"] = "# Evergreen notes" })
  h.child_setup_cache(child)
  child.api.nvim_win_set_cursor(0, { 1, 2 })

  child.lua(([=[
    require("obsidian.picker").find_notes = function(opts)
      _G.link_suggestion_query = opts.query
      opts.callback { %q }
    end
    require("obsidian.actions").link()
  ]=]):format(files["Evergreen notes.md"]))

  eq("Evergreen notes", child.lua_get [[_G.link_suggestion_query]])
  eq("[[Evergreen notes]] are useful", child.api.nvim_get_current_line())
end

T["uses an explicit visual range from a code action"] = function()
  local files = open_source("first target last", { ["target.md"] = "# Target" })
  child.api.nvim_win_set_cursor(0, { 1, 1 })

  child.lua(([[
    require("obsidian.picker").find_notes = function(opts)
      opts.callback { %q }
    end
    require("obsidian.actions").link({
      start = { line = 0, character = 6 },
      ["end"] = { line = 0, character = 12 },
    }, 0)
  ]]):format(files["target.md"]))

  eq("first [[target]] last", child.api.nvim_get_current_line())
end

T["creates a note from an explicit code action range"] = function()
  open_source "first Fresh last"
  child.api.nvim_win_set_cursor(0, { 1, 1 })

  child.lua [[
    require("obsidian.actions").link_new({
      start = { line = 0, character = 6 },
      ["end"] = { line = 0, character = 11 },
    }, 0)
  ]]

  eq(true, child.api.nvim_get_current_line():match "^first %[%[%d+%-[A-Z]+|Fresh%]%] last$" ~= nil)
end

T["keeps UTF-8 word ranges intact"] = function()
  local files = open_source("See Привет now", { ["привет.md"] = "# Привет" })
  child.api.nvim_win_set_cursor(0, { 1, 6 })

  child.lua(([[
    require("obsidian.picker").find_notes = function(opts)
      opts.callback { %q }
    end
    require("obsidian.actions").link()
  ]]):format(files["привет.md"]))

  eq("See [[привет|Привет]] now", child.api.nvim_get_current_line())
end

return T
