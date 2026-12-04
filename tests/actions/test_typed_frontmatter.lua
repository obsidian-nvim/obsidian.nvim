local h = dofile "tests/helpers.lua"
local T, child = h.child_vault()
local eq = MiniTest.expect.equality

local function open(yaml)
  h.write('{"types":{"due":"date","done":"checkbox"}}', child.Obsidian.dir / ".obsidian" / "types.json")
  local files = h.mock_vault_contents(child.Obsidian.dir, { ["note.md"] = "---\n" .. yaml .. "\n---\n" })
  child.cmd("edit " .. files["note.md"])
  child.api.nvim_win_set_cursor(0, { 2, 0 })
end

T["smart action flips typed booleans without disturbing the key or comment"] = function()
  open "Done:  false   # keep"
  child.type_keys "<CR>"
  eq("Done:  true   # keep", child.api.nvim_get_current_line())
  child.type_keys "<CR>"
  eq("Done:  false   # keep", child.api.nvim_get_current_line())
  child.api.nvim_set_current_line "Done:"
  child.type_keys "<CR>"
  eq("Done: true", child.api.nvim_get_current_line())
end

T["default date list uses field date; selection changes only the date"] = function()
  open [[due:  '2024-02-29'  # keep]]
  child.lua [[
    require('obsidian.picker').select = function(days, opts, done)
      assert(opts.format_item(days[1]) == '2024-02-29')
      assert(opts.format_item(days[2]) == '2024-03-01')
      done({days[2]})
    end
  ]]
  child.type_keys "<CR>"
  eq([[due:  '2024-03-01'  # keep]], child.api.nvim_get_current_line())
end

T["empty quoted dates and implicit nulls keep quotes and comment spacing"] = function()
  open [[due: "" # keep]]
  child.lua [[ Obsidian.opts.resolvers.date = function(_, cb)
    cb({timestamp=os.time {year=2024, month=2, day=29, hour=12}})
  end ]]
  child.type_keys "<CR>"
  eq([[due: "2024-02-29" # keep]], child.api.nvim_get_current_line())
  child.api.nvim_set_current_line "due:  # keep"
  child.type_keys "<CR>"
  eq("due:  2024-02-29 # keep", child.api.nvim_get_current_line())
  child.api.nvim_win_set_cursor(0, { 2, 18 })
  eq(false, child.lua_get [[require('obsidian.frontmatter.action').available()]])
end

T["date resolver cancellation and stale callbacks leave text alone"] = function()
  open "due: # keep"
  child.lua [[ Obsidian.opts.resolvers.date = function(ctx, cb)
    assert(ctx.intent == 'set_property' and ctx.key == 'due' and ctx.default_timestamp == nil)
    _G.finish = cb
  end ]]
  child.type_keys "<CR>"
  child.lua [[ finish(nil) ]]
  eq("due: # keep", child.api.nvim_get_current_line())
  child.type_keys "<CR>"
  child.api.nvim_set_current_line "due: 2025-01-01"
  child.lua [[ finish({timestamp=os.time()}) ]]
  eq("due: 2025-01-01", child.api.nvim_get_current_line())
end

T["untyped, nested and non-scalar values keep the existing smart action"] = function()
  open 'other: true\nnested:\n  done: false\ndue: [a, b]\ndone: "true"'
  for row = 2, 6 do
    child.api.nvim_win_set_cursor(0, { row, 0 })
    eq(false, child.lua_get [[require('obsidian.frontmatter.action').available()]])
  end
end

return T
