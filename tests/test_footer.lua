local eq = MiniTest.expect.equality
local h = dofile "tests/helpers.lua"

local T, child = h.child_vault {
  pre_case = [[
    Obsidian.opts.file.watch = false
    Obsidian.opts.footer.format = "{{words}} words, {{backlinks}} backlinks"
    Obsidian.opts.statusline.enabled = false
    local path = tostring(Obsidian.dir / "current.md")
    vim.fn.writefile({ "# Current" }, path)
    vim.cmd.edit(vim.fn.fnameescape(path))
    buf = vim.api.nvim_get_current_buf()
    footer = require "obsidian.footer"
    function changed(name, old_name)
      require("obsidian.lsp.watchfiles").handle { {
        path = tostring(Obsidian.dir / name),
        old_path = old_name and tostring(Obsidian.dir / old_name),
        new_path = old_name and tostring(Obsidian.dir / name),
        type = old_name and "renamed" or "changed",
      } }
    end
  ]],
}

-- Read the rendered status after the scheduled update, including when an event
-- should leave the previous status untouched.
local function update(action)
  return h.child_await(child, action .. [[
      vim.schedule(function() done(vim.b[buf].obsidian_status) end)
    ]], { desc = "footer update" })
end

local function count_searches()
  h.child_setup_cache(child, { enabled = false })
  child.lua [[
    searches = 0
    require("obsidian.search").find_backlinks_async = function(_, callback)
      searches = searches + 1
      callback(vim.fn.range(searches))
    end
  ]]
end

T["refreshes backlinks only for changes in other files"] = function()
  count_searches()
  eq("2 words, 1 backlinks", update "footer.start(0)")
  eq(
    "3 words, 1 backlinks",
    update [[
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "one two three" })
    vim.api.nvim_exec_autocmds("TextChanged", { buffer = buf })
  ]]
  )
  eq("3 words, 1 backlinks", update [[changed("current.md")]])
  eq("3 words, 2 backlinks", update [[changed("other.md")]])
  eq(vim.NIL, child.lua_get "vim.g.obsidian_footer_update_interval")
end

T["does not refresh backlinks for non-note or hidden file events"] = function()
  count_searches()
  eq("2 words, 1 backlinks", update "footer.start(buf)")
  eq("2 words, 1 backlinks", update [[changed("image.png")]])
  eq("2 words, 1 backlinks", update [[changed(".conform.123.current.md")]])
  eq("2 words, 2 backlinks", update [[changed("other.md")]])
  eq("2 words, 3 backlinks", update [[changed("new.md", "old.md")]])
end

T["event filter ignores hidden components above the workspace root"] = function()
  child.lua [[
    local Path = require "obsidian.path"
    local parent = vim.fs.dirname(tostring(Obsidian.dir))
    local root = Path.new(vim.fs.joinpath(parent, ".vaults", "main")):resolve()
    local ws = { root = root, name = "main" }
    function affects(name)
      return footer._event_affects_backlinks({ path = vim.fs.joinpath(tostring(root), name) }, ws)
    end
    outside = footer._event_affects_backlinks({ path = vim.fs.joinpath(parent, "elsewhere", "note.md") }, ws)
  ]]
  eq(true, child.lua_get [[affects("note.md")]])
  eq(false, child.lua_get [[affects(".conform.1.note.md")]])
  eq(false, child.lua_get [[affects(".trash/note.md")]])
  eq(false, child.lua_get [[affects("image.png")]])
  eq(false, child.lua_get "outside")
end

T["does not compute backlinks when no display format uses them"] = function()
  count_searches()
  child.lua [[Obsidian.opts.footer.format = "{{words}} words"]]
  eq("2 words", update "footer.start(buf)")
  eq("2 words", update [[changed("other.md")]])
  eq(0, child.lua_get "searches")
end

T["uses cached backlinks and retains them on text updates"] = function()
  h.write("[[current]]", child.Obsidian.dir / "other.md")
  h.child_setup_cache(child)
  child.lua [[
    require("obsidian.search").find_backlinks_async = function() error("unexpected backlink search") end
    local cache = require "obsidian.cache"
    local ready = cache.is_ready
    cache.is_ready = function() return false end
    cache.when_ready = function(callback)
      resume = function()
        cache.is_ready = ready
        callback()
      end
    end
  ]]
  update "footer.start(buf)"
  eq("2 words, 1 backlinks", update "resume()")
  child.lua [[
    vim.cmd.edit(vim.fn.fnameescape(tostring(Obsidian.dir / "other.md")))
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "removed link" })
  ]]
  eq("2 words, 1 backlinks", update [[vim.api.nvim_exec_autocmds("TextChanged", { buffer = buf })]])
  eq("2 words, 0 backlinks", update [[changed("other.md")]])
end

T["counts words in the attached buffer after changing focus"] = function()
  child.lua [[Obsidian.opts.footer.format = "{{words}} words"]]
  eq(
    "2 words",
    update [[
    footer.start(0)
    vim.cmd.enew()
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "different" })
  ]]
  )
end

return T
