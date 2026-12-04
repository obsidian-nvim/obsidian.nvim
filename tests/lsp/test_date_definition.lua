local h = dofile "tests/helpers.lua"
local uri = require("obsidian.compat").uri
local T, child = h.child_vault()
local eq = MiniTest.expect.equality

local function types(contents)
  h.write(contents, child.Obsidian.dir / ".obsidian" / "types.json")
end

local function definition(row, col)
  return child.lua(
    [[
      local row, col = ...
      local locations
      require("obsidian.lsp.handlers.definition")({
        textDocument = { uri = require("obsidian.compat").uri.from_buf(0) },
        position = { line = row, character = col },
      }, function(_, result)
        locations = result
      end)
      return locations
    ]],
    { row, col }
  )
end

T["typed date follows configured daily path, including unsaved edits"] = function()
  types '{"types":{"due":"date","other":"text"}}'
  child.lua [[Obsidian.opts.daily_notes.folder = "daily"]]
  child.lua [[Obsidian.opts.daily_notes.date_format = "YYYY/MM/YYYY-MM-DD"]]
  local files = h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = '---\ndue: "2024-02-29"\nother: 2024-02-29\n---',
    ["daily/2024/02/2024-02-29.md"] = "# Leap day",
    ["daily/2024/03/2024-03-01.md"] = "# March",
  })
  child.cmd("edit " .. files["source.md"])
  local result = definition(1, 10)
  eq(1, #result)
  eq(vim.fs.normalize(files["daily/2024/02/2024-02-29.md"]), vim.fs.normalize(uri.to_fname(result[1].uri)))
  eq({}, definition(1, 1)) -- property key
  eq({}, definition(1, 5)) -- opening quote
  eq({}, definition(1, 16)) -- closing quote
  eq({}, definition(2, 10)) -- date-looking text property

  child.api.nvim_buf_set_lines(0, 1, 2, false, { 'due: "2024-03-01"' })
  result = definition(1, 10)
  eq(vim.fs.normalize(files["daily/2024/03/2024-03-01.md"]), vim.fs.normalize(uri.to_fname(result[1].uri)))
end

T["date lookup uses the source workspace's schema and daily settings without selecting it"] = function()
  local files = h.mock_vault_contents(child.Obsidian.dir, {
    ["project/source.md"] = "---\ndue: 2024-02-29\n---",
    ["project/.obsidian/types.json"] = '{"types":{"due":"date"}}',
  })
  child.lua [[
    local root = tostring(Obsidian.dir)
    require('obsidian.workspace').setup {
      { name = 'selected', path = root, overrides = { daily_notes = { enabled = false } } },
      { name = 'source', path = root .. '/project', overrides = {
        daily_notes = { enabled = true, folder = 'journal', date_format = 'YYYY/MM-DD' },
      } },
    }
    require('obsidian.api').confirm = function() return 'Yes' end
  ]]
  child.cmd("edit " .. files["project/source.md"])
  child.lua [[require('obsidian.workspace').set('selected')]]
  local result = definition(1, 8)
  local target = child.Obsidian.dir / "project" / "journal" / "2024" / "02-29.md"
  eq(1, #result)
  eq(vim.fs.normalize(tostring(target)), vim.fs.normalize(uri.to_fname(result[1].uri)))
  eq(true, target:is_file())
  eq("selected", child.lua_get [[require('obsidian.workspace').current().name]])
end

T["go to definition opens an existing daily note"] = function()
  types '{"types":{"due":"date"}}'
  local files = h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "---\ndue: 2024-02-29\n---",
    ["2024-02-29.md"] = "# Leap day",
  })
  child.cmd("edit " .. files["source.md"])
  child.api.nvim_win_set_cursor(0, { 2, 9 })
  child.lua "vim.lsp.buf.definition()"
  h.child_wait_for_buf_name(child, files["2024-02-29.md"])
end

T["ignores untyped, malformed, nested, invalid and disabled dates"] = function()
  local files = h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "---\ndue: 2024-02-29\nnested:\n  due: 2024-02-29\n---\n",
  })
  child.cmd("edit " .. files["source.md"])
  eq({}, definition(1, 10)) -- no types.json
  types '{"types":{"due":"text"}}'
  eq({}, definition(1, 10))
  types "{broken"
  eq({}, definition(1, 10))
  types '{"types":{"due":"date"}}'
  eq({}, definition(3, 12)) -- nested
  child.api.nvim_buf_set_lines(0, 1, 2, false, { "due: 2024-02-30" })
  eq({}, definition(1, 10))
  child.lua [[Obsidian.opts.daily_notes.enabled = false]]
  child.api.nvim_buf_set_lines(0, 1, 2, false, { "due: 2024-02-29" })
  eq({}, definition(1, 10))
end

T["missing daily note requires confirmation before creation"] = function()
  types '{"types":{"due":"date"}}'
  local files = h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "---\ndue: 2024-02-29\n---",
  })
  child.cmd("edit " .. files["source.md"])
  child.lua [[require("obsidian.api").confirm = function() return "No" end]]
  eq({}, definition(1, 10))
  local target = child.Obsidian.dir / "2024-02-29.md"
  eq(false, target:exists())
  child.lua [[require("obsidian.api").confirm = function() return "Yes" end]]
  local result = definition(1, 10)
  eq(1, #result)
  eq(vim.fs.normalize(tostring(target)), vim.fs.normalize(uri.to_fname(result[1].uri)))
  eq(true, target:exists())
end

return T
