local h = dofile "tests/helpers.lua"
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
        textDocument = { uri = vim.uri_from_bufnr(0) },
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
  eq(vim.fs.normalize(files["daily/2024/02/2024-02-29.md"]), vim.fs.normalize(vim.uri_to_fname(result[1].uri)))
  eq({}, definition(1, 5)) -- property key
  eq({}, definition(2, 10)) -- date-looking text property

  child.api.nvim_buf_set_lines(0, 1, 2, false, { 'due: "2024-03-01"' })
  result = definition(1, 10)
  eq(vim.fs.normalize(files["daily/2024/03/2024-03-01.md"]), vim.fs.normalize(vim.uri_to_fname(result[1].uri)))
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
  eq(vim.fs.normalize(tostring(target)), vim.fs.normalize(vim.uri_to_fname(result[1].uri)))
  eq(true, target:exists())
end

return T
