local h = dofile "tests/helpers.lua"
local T, child = h.child_vault()
local eq = MiniTest.expect.equality

local function open_note(text)
  local files = h.mock_vault_contents(child.Obsidian.dir, { ["note.md"] = text })
  child.cmd("edit " .. files["note.md"])
  h.child_wait_for_lsp_client(child, "obsidian-ls")
end

local function pull(uri)
  return h.child_await(
    child,
    ([=[
    local client = vim.lsp.get_clients({ name = 'obsidian-ls' })[1]
    assert(client:request('textDocument/diagnostic', { textDocument = { uri = %s } }, function(err, result)
      done(err or result)
    end, 0))
  ]=]):format(uri and ("%q"):format(uri) or "vim.uri_from_bufnr(0)")
  )
end

T["full document report identifies only later definitions in note prose"] = function()
  open_note(table.concat({
    "---",
    "example: ^keep",
    "---",
    "```md",
    "example ^keep",
    "[^n]: ignored",
    "```",
    "<!--",
    "ignored ^keep",
    "-->",
    "%%",
    "[^n]: ignored",
    "%%",
    "",
    "    code ^keep",
    "literal x^keep",
    [[escaped \^keep]],
    "first ^keep",
    "猫 🐈 ^keep",
    "[^n]: first",
    "[^n] and [^n] and [[Future note]]",
    "[^n]: later",
    "`example ^keep`",
  }, "\n"))
  local res = pull()
  eq("full", res.kind)
  eq(2, #res.items)
  local block, footnote = unpack(res.items)
  eq({ "obsidian-ls", "duplicate_block_id", 2 }, { block.source, block.code, block.severity })
  eq({ start = { line = 18, character = 9 }, ["end"] = { line = 18, character = 14 } }, block.range)
  eq(true, block.message:find("line 18", 1, true) ~= nil)
  eq("duplicate_footnote", footnote.code)
  eq({ start = { line = 21, character = 0 }, ["end"] = { line = 21, character = 4 } }, footnote.range)
  eq(true, footnote.message:find("line 20", 1, true) ~= nil)
  child.lua [=[vim.api.nvim_buf_set_lines(0, 0, -1, false, {"just [[Future note]]"})]=]
  eq({ kind = "full", items = {} }, pull())
end

T["native client populates and clears its own diagnostics on unsaved edits"] = function()
  open_note "first ^id\nsecond ^id"
  h.child_wait(child, [[return #vim.diagnostic.get(0, {severity = vim.diagnostic.severity.WARN}) == 1]])
  child.lua [[vim.api.nvim_buf_set_lines(0, 1, -1, false, {"second ^other"})]]
  h.child_wait(child, [[return #vim.diagnostic.get(0) == 0]])
end

T["configured sources compose, disable and fail independently"] = function()
  open_note "a ^dup\nb ^dup\n[^n]: a\n[^n]: b"
  child.lua [[
    local Range = require 'obsidian.range'
    Obsidian.opts.diagnostics.rules.duplicate_block_id = false
    Obsidian.opts.diagnostics.rules.broken = function(_, report)
      report(Range.new(0, 0, 0, 1), 'partial')
      report(Range.new(99, 0, 99, 1), 'outside snapshot')
    end
    Obsidian.opts.diagnostics.rules.custom = function(ctx, report)
      assert(ctx.document.lines[1] == 'a ^dup')
      report(Range.new(0, 0, 0, 1), 'custom message', vim.lsp.protocol.DiagnosticSeverity.Information)
    end
  ]]
  local res = pull()
  eq(2, #res.items)
  eq({ "custom", 3, "duplicate_footnote" }, { res.items[1].code, res.items[1].severity, res.items[2].code })
  child.lua [[Obsidian.opts.diagnostics.enabled = false]]
  eq({ kind = "full", items = {} }, pull())
end

T["request uses its URI, not the current buffer; absent note is not loaded"] = function()
  open_note "a ^id\nb ^id"
  local uri = child.lua_get "vim.uri_from_bufnr(0)"
  child.cmd "enew"
  eq(1, #pull(uri).items)
  eq({ kind = "full", items = {} }, pull(uri .. ".missing"))
  eq(-1, child.lua_get(("vim.fn.bufnr(vim.uri_to_fname(%q))"):format(uri .. ".missing")))
end

T["a hidden note keeps its workspace's disabled rule"] = function()
  open_note "root ^id\nroot again ^id"
  child.lua [[
    local path = tostring(Obsidian.dir / 'nested')
    vim.fn.mkdir(path, 'p')
    local ws = require('obsidian.workspace').new {
      path = path, strict = true, overrides = { diagnostics = { rules = { duplicate_block_id = false } } },
    }
    table.insert(Obsidian.workspaces, ws)
    vim.fn.writefile({'nested ^id', 'nested again ^id'}, path .. '/nested.md')
    vim.cmd.edit(vim.fn.fnameescape(path .. '/nested.md'))
  ]]
  local uri = child.lua_get "vim.uri_from_bufnr(0)"
  child.cmd("edit " .. tostring(child.Obsidian.dir / "note.md"))
  eq(1, #pull().items)
  eq({ kind = "full", items = {} }, pull(uri))
end

return T
