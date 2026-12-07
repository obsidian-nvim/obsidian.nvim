local h = dofile "tests/helpers.lua"
local T, child = h.child_vault()
local eq = MiniTest.expect.equality

local function start(files, enabled)
  local paths = h.child_mock_vault_contents(child, files)
  if enabled ~= false then
    child.lua [[Obsidian.opts.diagnostics.workspace = true]]
  end
  child.cmd("edit " .. paths["open.md"])
  h.child_wait_for_lsp_client(child, "obsidian-ls")
  child.lua [[_G.client = vim.lsp.get_clients({name='obsidian-ls'})[1] ]]
  return paths
end

local function pull(previous)
  return h.child_await(
    child,
    ([[
    assert(_G.client:request('workspace/diagnostic', {identifier='obsidian-ls', previousResultIds=%s}, function(err, result)
      done(err or result)
    end, 0))
  ]]):format(vim.inspect(previous or {}))
  )
end

T["root-scoped pull reports closed sources and only retracts its own previous URIs"] = function()
  child.lua [[Obsidian.opts.file.ignore_filters = {"ignored.md"}]]
  local paths = start {
    ["open.md"] = "editor",
    ["closed.md"] = "猫 [read](./old%20name.md#Title)",
    ["sub/good.md"] = "[ok](../open.md)",
    ["templates/no.md"] = "[skip](./bad.md)",
    ["ignored.md"] = "[skip](./bad.md)",
    ["examples.md"] = "---\nlink: '[x](./bad.md)'\n---\n```md\n[x](./bad.md)\n```\n`[x](./bad.md)`\n%% [x](./bad.md) %%\n[[Future]] [url](https://example.org/absent.md) [outside](../outside.md)",
  }
  eq(true, child.lua_get "_G.client.server_capabilities.diagnosticProvider.workspaceDiagnostics")
  local uri = vim.uri_from_fname(paths["closed.md"])
  local result = pull()
  eq(1, #result.items)
  local report = result.items[1]
  eq({ uri, "full", vim.NIL, 1 }, { report.uri, report.kind, report.version, #report.items })
  local diag = report.items[1]
  eq({ "obsidian-ls", "broken_relative_link", 2 }, { diag.source, diag.code, diag.severity })
  eq({ start = { line = 0, character = 11 }, ["end"] = { line = 0, character = 26 } }, diag.range)
  eq(true, type(report.resultId) == "string")
  eq(-1, child.lua_get(("vim.fn.bufnr(%q)"):format(paths["closed.md"])))

  local previous = { { uri = uri, value = report.resultId }, { uri = "file:///other-vault/n.md", value = "foreign" } }
  eq({ { uri = uri, version = vim.NIL, kind = "unchanged", resultId = report.resultId } }, pull(previous).items)
  h.write("# Target", child.Obsidian.dir / "old name.md")
  eq({ { uri = uri, version = vim.NIL, kind = "full", items = {} } }, pull(previous).items)
  vim.fn.delete(paths["closed.md"])
  eq({ { uri = uri, version = vim.NIL, kind = "full", items = {} } }, pull(previous).items)
end

T["a client still checks its own vault after switching to a nested workspace"] = function()
  local paths =
    start { ["open.md"] = "editor", ["old.md"] = "[x](./gone.md)", ["nested/new.md"] = "[other](./gone.md)" }
  child.lua [[
    _G.original_ws = Obsidian.workspace
    _G.original_ws.overrides = { diagnostics = { workspace = true } }
    local Workspace = require 'obsidian.workspace'
    local ws = Workspace.new {path=tostring(Obsidian.dir / 'nested'), strict=true}
    table.insert(Obsidian.workspaces, ws)
    Workspace.set(ws)
  ]]
  local reports = pull().items
  child.lua [[require('obsidian.workspace').set(_G.original_ws)]]
  eq(1, #reports)
  eq(vim.uri_from_fname(paths["old.md"]), reports[1].uri)
end

T["workspace checks are opt-in and document diagnostics still work without them"] = function()
  start({ ["open.md"] = "[link](./missing.md)\nfirst ^dup\nsecond ^dup" }, false)
  eq(false, child.lua_get "_G.client.server_capabilities.diagnosticProvider.workspaceDiagnostics")
  h.child_wait(child, [[return #vim.diagnostic.get(0) == 1]])
  eq("duplicate_block_id", child.lua_get "vim.diagnostic.get(0)[1].code")
end

T["workspace and document pulls use unsaved text, not the source on disk"] = function()
  start { ["open.md"] = "no issue" }
  child.lua [[vim.api.nvim_buf_set_lines(0, 0, -1, false, {'[link](./missing.md)'})]]
  local report = pull().items[1]
  eq("broken_relative_link", report.items[1].code)
  eq(true, type(report.version) == "number")
  h.child_wait(child, [[return #vim.diagnostic.get(0) == 1]])
  eq("broken_relative_link", child.lua_get "vim.diagnostic.get(0)[1].code")
end

T["native Neovim workspace pull shows and refreshes diagnostics for unopened notes"] = function()
  if not vim.lsp.buf.workspace_diagnostics then
    MiniTest.skip "Neovim 0.12+ workspace pull UI"
  end
  local paths = start { ["open.md"] = "[link](./target.md)", ["closed.md"] = "[link](./target.md)" }
  child.lua [[vim.lsp.buf.workspace_diagnostics {client_id = _G.client.id}]]
  h.child_wait(child, [[return #vim.diagnostic.get(nil, {severity=vim.diagnostic.severity.WARN}) == 2]])
  eq(0, child.lua_get(("vim.fn.bufloaded(%q)"):format(paths["closed.md"])))
  -- Deliver an actual watched-file notification without relying on OS watcher timing.
  child.lua [[
    local target = tostring(Obsidian.dir / 'target.md')
    vim.fn.writefile({'# Target'}, target)
    _G.client:notify('workspace/didChangeWatchedFiles', {changes={{uri=vim.uri_from_fname(target),type=1}}})
  ]]
  local closed_buf = child.lua_get(("vim.fn.bufnr(%q)"):format(paths["closed.md"]))
  h.child_wait(child, ("return #vim.diagnostic.get(%d) == 0"):format(closed_buf))
  -- 0.12.0 refreshes *either* workspace or document pulls. The open buffer
  -- won't consume workspace reports; its next edit triggers a document pull.
  child.lua [[vim.api.nvim_buf_set_lines(0, -1, -1, false, {'edited'})]]
  h.child_wait(child, [[return #vim.diagnostic.get(nil) == 0]])
end

T["cancelled scans settle the original RPC request without a partial report"] = function()
  start { ["open.md"] = "editor", ["closed.md"] = "[missing](./gone.md)" }
  local result = h.child_await(
    child,
    [[
    local sent, id = _G.client:request('workspace/diagnostic', {previousResultIds={}}, function(err, report)
      done({code=err and err.code, report=report})
    end)
    assert(sent)
    _G.client:cancel_request(id)
  ]]
  )
  eq({ code = -32800 }, result)
end

return T
