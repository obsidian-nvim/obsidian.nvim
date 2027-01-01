local uri = require "obsidian.uri"
local eq = MiniTest.expect.equality
local T = MiniTest.new_set()

T["supported actions and canonical forms"] = function()
  for _, action in ipairs { "open", "new", "daily", "unique", "search", "choose-vault" } do
    eq(true, uri.supports(action))
    eq("obsidian://" .. action, assert(uri.format { action = action }))
  end
  for _, action in ipairs { "advanced-uri", "unknown", "open?file=x", "OPEN" } do
    eq(false, uri.supports(action))
  end
  eq(
    "obsidian://advanced-uri?filepath=A%2FB.md&line=2&vault=Notes",
    assert(uri.format {
      action = "advanced-uri",
      vault = "Notes",
      filepath = "A/B.md",
      line = 2,
    })
  )
end

T["encodes decoded scalars and presence flags"] = function()
  local request = {
    action = "new",
    file = "Inbox/Note",
    vault = "N",
    content = "A & B + 5% = %26\n中\\x",
    append = true,
    silent = true,
    prepend = false,
    overwrite = false,
    clipboard = false,
    pane_type = "tab",
    heading = "Heading",
    spacing = "inline",
  }
  local before = vim.deepcopy(request)
  local text = assert(uri.format(request))
  eq(
    "obsidian://new?append&content=A%20%26%20B%20%2B%205%25%20%3D%20%2526%0A%E4%B8%AD%5Cx&file=Inbox%2FNote&heading=Heading&paneType=tab&silent&spacing=inline&vault=N",
    text
  )
  eq(before, request)
  local parsed = assert(uri.parse(text))
  for _, field in ipairs {
    "action",
    "file",
    "vault",
    "content",
    "append",
    "silent",
    "prepend",
    "overwrite",
    "clipboard",
    "pane_type",
    "heading",
    "spacing",
  } do
    eq(request[field], parsed[field])
  end
  eq("obsidian://new?content=", assert(uri.format { action = "new", content = "" }))
  eq("obsidian://new", assert(uri.format { action = "new", silent = false }))
  eq(true, uri.parse("obsidian://open?overwrite=false").overwrite)
end

T["anchors use the effective target"] = function()
  local text = assert(uri.format { action = "open", file = "File", path = "/vault/Note.md", anchor = "#^block" })
  eq("obsidian://open?file=File&path=%2Fvault%2FNote.md%23%5Eblock", text)
  local parsed = assert(uri.parse(text))
  eq("#^block", parsed.anchor)
  eq("/vault/Note.md", parsed.path)
  eq("obsidian://open?file=Note%23Heading", assert(uri.format { action = "open", file = "Note", anchor = "#Heading" }))
  eq(nil, uri.format { action = "open", anchor = "#orphan" })
  eq(nil, uri.format { action = "open", file = "Note#Old", anchor = "#New" })
  eq(nil, uri.format { action = "open", file = "Note", anchor = "heading" })
end

T["ignores parser metadata without mutating it"] = function()
  local parsed = assert(uri.parse "obsidian://open?file=Note.md&x-success=evil&silent=false")
  local before = vim.deepcopy(parsed)
  eq("obsidian://open?file=Note&silent", assert(uri.format(parsed)))
  eq(before, parsed)
end

T["rejects invalid requests"] = function()
  for _, request in ipairs {
    false,
    {},
    { action = "unknown" },
    { action = "open?x=y" },
    { action = "open", content = 1 },
    { action = "open", append = 0 },
    { action = "open", typo = "value" },
    { action = "open", params = "bad" },
    { action = "advanced-uri", line = 0 },
    { action = "advanced-uri", line = 1.5 },
    { action = "advanced-uri", line = math.huge },
    { action = "advanced-uri", file = "wrong" },
    { action = "open", filepath = "wrong" },
  } do
    local text, err = uri.format(request)
    eq(nil, text)
    eq("string", type(err))
  end
end

local child = MiniTest.new_child_neovim()
T["cold import has no execution dependencies"] = function()
  child.restart { "--clean", "--noplugin" }
  local ok, result = pcall(
    child.lua,
    [[
    vim.opt.runtimepath:prepend(vim.fn.getcwd())
    local uri = require 'obsidian.uri'
    assert(uri.scheme('HTTPS://example') == 'https')
    assert(uri.is_uri('https://example'))
    assert(uri.encode('a b') == 'a%20b')
    assert(uri.parse('obsidian://new').action == 'new')
    assert(uri.supports('new'))
    assert(uri.format({action = 'new', content = 'a&b'}))
    assert(uri.is_mutating(uri.parse('obsidian://new')))
    for name in pairs(package.loaded) do
      assert(not name:match('^obsidian%.uri%.handlers') and not ({
        ['obsidian'] = true, ['obsidian.workspace'] = true, ['obsidian.path'] = true,
        ['obsidian.note'] = true, ['obsidian.picker'] = true, ['obsidian.search'] = true,
        ['obsidian.actions'] = true, ['obsidian.api'] = true, ['obsidian.log'] = true,
      })[name], name)
    end
    return true
  ]]
  )
  child.stop()
  assert(ok, result)
  eq(true, result)
end

return T
