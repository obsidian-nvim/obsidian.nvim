local h = dofile "tests/helpers.lua"
local T, child = h.child_vault()
local eq = MiniTest.expect.equality

local function setup(schema, yaml)
  h.write(schema, child.Obsidian.dir / ".obsidian" / "types.json")
  local files = h.mock_vault_contents(child.Obsidian.dir, { ["source.md"] = "---\n" .. yaml .. "\n---\n# Body" })
  child.cmd("edit " .. files["source.md"])
end

T["reads typed YAML in source order without coercion"] = function()
  setup(
    '{"types":{"title":"text","stars":"number","done":"checkbox","when":"datetime","due":"date","people":"multitext","tags":"tags"}}',
    "Title: hello\nstars: 0\ndone: false\nwhen: 2024-01-01T10:30\ndue:\npeople:\n  - Alice\n  - Bob\ntags: []\naliases: []\ncssclasses: []\nother: hi"
  )
  eq(
    { "text", "number", "checkbox", "datetime", "date", "multitext", "tags", "aliases", "multitext", "untyped" },
    child.lua [[
    properties = require('obsidian.frontmatter.types').list(0)
    return vim.tbl_map(function(p) return p.type or 'untyped' end, properties)
  ]]
  )
  eq(false, child.lua_get "properties[3].value")
  eq({ "Alice", "Bob" }, child.lua_get "properties[6].value")
  eq(false, child.lua_get "properties[8].explicit")
  eq(true, child.lua_get "properties[5].value == vim.NIL")
end

T["note metadata and property results cannot mutate the shared YAML snapshot"] = function()
  setup("{}", "items: [one, two]\ndone: false")
  child.lua [[
    local note = require('obsidian.note').from_buffer(0)
    note.metadata.items[1] = 'changed'
    note.frontmatter_elements[1].range.start_col = 0
    local properties = require('obsidian.frontmatter.types').list(0)
    properties[1].value[2] = 'changed'
  ]]
  eq({ "one", "two" }, child.lua_get [[require('obsidian.frontmatter.types').list(0)[1].value]])
  eq(8, child.lua_get [[require('obsidian.note').from_buffer(0).frontmatter_elements[1].range.start_col]])
  child.api.nvim_buf_set_lines(0, 1, 2, false, { "items: [updated]" })
  eq({ "updated" }, child.lua_get [[require('obsidian.frontmatter.types').list(0)[1].value]])
end

T["templates, non-notes and incomplete frontmatter do not use the selected schema"] = function()
  local files = h.mock_vault_contents(child.Obsidian.dir, {
    [".obsidian/types.json"] = '{"types":{"due":"date"}}',
    ["templates/note.md"] = "---\ndue:\n---",
    ["note.txt"] = "---\ndue:\n---",
    ["unclosed.md"] = "---\ndue:",
    ["broken.md"] = "---\ndue:\ndue: duplicate\n---",
  })
  for _, name in ipairs { "templates/note.md", "note.txt", "unclosed.md", "broken.md" } do
    child.cmd("edit " .. files[name])
    eq({}, child.lua_get [[require('obsidian.frontmatter.types').list(0)]])
  end
  child.cmd "enew"
  child.api.nvim_buf_set_lines(0, 0, -1, false, { "---", "due:", "---" })
  eq({}, child.lua_get [[require('obsidian.frontmatter.types').list(0)]])
end

T["action updates only the selected vault declaration, not the note"] = function()
  setup('{"types":{"DUE":"text","unknown":"future"},"other":{"keep":true}}', "Due: 2024-01-01")
  eq(
    true,
    child.lua [[
    local action
    require('obsidian.lsp.handlers.code_action')({textDocument={uri=require('obsidian.compat').uri.from_buf(0)},range={start={line=1,character=0},['end']={line=1,character=0}}},function(_, actions)
      action = vim.iter(actions):find(function(a) return a.command.command == 'obsidian.set_property_type' end)
    end)
    local function run(choice)
      vim.ui.select = function(_, _, cb) cb(choice) end
      assert(not require('obsidian.lsp.commands').execute(action.command))
    end
    local file = tostring(Obsidian.dir)..'/.obsidian/types.json'
    local before = vim.fn.readfile(file)
    run(nil)
    assert(vim.deep_equal(before,vim.fn.readfile(file)))
    run('date')
    return not vim.bo.modified and vim.deep_equal(vim.json.decode(vim.fn.readfile(file)[1]), {types={due='date',unknown='future'},other={keep=true}})
  ]]
  )
end

T["missing registry is created only on assignment"] = function()
  setup("{}", "due:")
  eq(
    "date",
    child.lua [[
    local t, dir = require('obsidian.frontmatter.types'), tostring(Obsidian.dir)
    local file = dir .. '/.obsidian/types.json'
    vim.fn.delete(file)
    assert(not t.list(0)[1].explicit and vim.fn.filereadable(file) == 0)
    t.set(dir, 'due', 'date')
    return t.list(0)[1].type
  ]]
  )
end

T["malformed registry is never replaced"] = function()
  setup("{broken", "due:")
  eq(
    false,
    child.lua [[ return (pcall(require('obsidian.frontmatter.types').set,tostring(Obsidian.dir),'due','date')) ]]
  )
  eq("{broken", child.lua_get "vim.fn.readfile(tostring(Obsidian.dir)..'/.obsidian/types.json')[1]")
end

return T
