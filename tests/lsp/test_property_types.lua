local h = dofile "tests/helpers.lua"
local T, child = h.child_vault()
local eq = MiniTest.expect.equality

local function setup(schema, yaml)
  h.write(schema, child.Obsidian.dir / ".obsidian" / "types.json")
  local files = h.mock_vault_contents(child.Obsidian.dir, { ["source.md"] = "---\n" .. yaml .. "\n---\n# Body" })
  child.cmd("edit " .. files["source.md"])
end

T["reads typed YAML without coercion; hints only for explicit declarations in range"] = function()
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
  eq(
    { "(multitext)" },
    child.lua [[
    local hints = require('obsidian.frontmatter.types').hints(0, {start={line=6,character=0}, ['end']={line=9,character=0}})
    return vim.tbl_map(function(hint) return hint.label end, hints)
  ]]
  )
end

T["action updates only the selected vault declaration, not the note"] = function()
  setup('{"types":{"DUE":"text","unknown":"future"},"other":{"keep":true}}', "Due: 2024-01-01")
  eq(
    true,
    child.lua [[
    local action
    require('obsidian.lsp.handlers.code_action')({textDocument={uri=vim.uri_from_bufnr(0)},range={start={line=1,character=0},['end']={line=1,character=0}}},function(_, actions)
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
