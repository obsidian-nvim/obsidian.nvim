local h = dofile "tests/helpers.lua"
local eq = MiniTest.expect.equality
local T, child = h.child_vault()

local function hover_contents()
  child.lua [[
    _G.hover_result = nil
    require("obsidian.lsp.handlers.hover")(nil, function(_, hover)
      _G.hover_result = hover
    end, nil)
  ]]
  h.child_wait(child, "return _G.hover_result ~= nil", { desc = "hover result" })
  return child.lua_get "_G.hover_result.contents"
end

local function expect_hover_contains(needle)
  local contents = hover_contents()
  assert(contents, "expected hover contents")
  assert(contents:find(needle, 1, true), ("expected hover to contain %q, got:\n%s"):format(needle, contents))
end

T["emits an event for hover buffers"] = function()
  child.lua [[
    _G.hover_event = nil
    vim.api.nvim_create_autocmd("User", {
      pattern = "ObsidianHover",
      callback = function(ev)
        _G.hover_event = ev.data
      end,
    })

    local source_buf = vim.api.nvim_get_current_buf()
    local hover_buf, hover_win = vim.lsp.util.open_floating_preview(
      { "![image](" .. vim.fn.getcwd() .. "/image.png)" },
      "markdown",
      { focus_id = "textDocument/hover", close_events = {} }
    )
    _G.hover_ids = { source_buf = source_buf, buf = hover_buf, win = hover_win }
  ]]

  h.child_wait(child, "return _G.hover_event ~= nil", { desc = "ObsidianHover event" })
  eq(child.lua_get "_G.hover_event.buf", child.lua_get "_G.hover_ids.buf")
  eq(child.lua_get "_G.hover_event.win", child.lua_get "_G.hover_ids.win")
  eq(child.lua_get "_G.hover_event.source_buf", child.lua_get "_G.hover_ids.source_buf")

  child.lua [[vim.api.nvim_win_close(_G.hover_ids.win, true)]]
end

T["previews links"] = function()
  local files = h.mock_vault_contents(child.Obsidian.dir, {
    ["referencer.md"] = [==[[[target]]
[target](./target.md)
[[target#Heading]]
[[target#^block]]
[[#Local Heading]]
[[#^local-block]]
footnote[^1]
Local block text ^local-block
## Local Heading
[^1]: footnote text]==],
    ["target.md"] = [==[---
title: Secret metadata
---
Intro body

## Heading
Heading body
### Nested
Nested body

Target block text ^block

## Next
Other body]==],
  })

  child.cmd("edit " .. files["referencer.md"])

  child.api.nvim_win_set_cursor(0, { 1, 2 })
  local body = hover_contents()
  assert(body:find("Intro body", 1, true) and not body:find("Secret metadata", 1, true), body)

  child.api.nvim_win_set_cursor(0, { 2, 2 })
  expect_hover_contains "Intro body"

  child.api.nvim_win_set_cursor(0, { 3, 2 })
  local heading = hover_contents()
  assert(heading:find("Heading body", 1, true) and heading:find("Nested body", 1, true), heading)
  assert(not heading:find("Other body", 1, true), heading)

  child.api.nvim_win_set_cursor(0, { 4, 2 })
  expect_hover_contains "Target block text ^block"

  child.api.nvim_win_set_cursor(0, { 5, 2 })
  expect_hover_contains "## Local Heading"

  child.api.nvim_win_set_cursor(0, { 6, 2 })
  expect_hover_contains "Local block text ^local-block"

  child.api.nvim_win_set_cursor(0, { 7, 10 })
  expect_hover_contains "[^1]: footnote text"

  child.api.nvim_win_set_cursor(0, { 8, 17 })
  expect_hover_contains "Local block text ^local-block"
end

T["uses the hover resolver with a resolved section"] = function()
  local files = h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[[target#Heading]]",
    ["target.md"] = "## Heading\nBody",
  })
  child.cmd("edit " .. files["source.md"])
  child.lua [[
    Obsidian.opts.resolvers.note_preview = function(ctx, done)
      vim.schedule(function()
        done(ctx.scope .. ":" .. ctx.section.header .. ":" .. require("obsidian.resolvers").default_note_preview(ctx))
      end)
    end
  ]]
  child.api.nvim_win_set_cursor(0, { 1, 2 })
  expect_hover_contains "lsp.hover:Heading:## Heading\nBody"
end

T["resolves encoded heading links"] = function()
  local files = h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[link](target.md#Space%20Heading)",
    ["target.md"] = "## Space Heading\nHeading body",
  })
  child.cmd("edit " .. files["source.md"])
  child.api.nvim_win_set_cursor(0, { 1, 2 })
  expect_hover_contains "## Space Heading\nHeading body"
end

T["previews unsaved target contents and long notes"] = function()
  local files = h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[[target#Late]]",
    ["target.md"] = string.rep("line\n", 550) .. "## Late\nDisk body",
  })
  child.cmd("edit " .. files["target.md"])
  child.lua [[vim.api.nvim_buf_set_lines(0, -1, -1, false, { "Unsaved body" })]]
  child.cmd("hide edit " .. files["source.md"])
  child.api.nvim_win_set_cursor(0, { 1, 2 })
  expect_hover_contains "Unsaved body"
end

T["hover uses the request buffer and position and responds when no target exists"] = function()
  local files = h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[[target]]\n[[missing]]\nordinary text",
    ["target.md"] = "Target body",
  })
  child.cmd("edit " .. files["source.md"])
  local result = h.child_await(
    child,
    [[
    local params = { textDocument = { uri = vim.uri_from_bufnr(0) }, position = { line = 0, character = 2 } }
    vim.api.nvim_win_set_cursor(0, { 3, 0 })
    require("obsidian.lsp.handlers.hover")(params, function(_, hover) done(hover and hover.contents) end)
  ]]
  )
  eq("Target body", result)
  local missing = h.child_await(
    child,
    [[
    local params = { textDocument = { uri = vim.uri_from_bufnr(0) }, position = { line = 1, character = 2 } }
    require("obsidian.lsp.handlers.hover")(params, function(_, hover) done(hover == nil) end)
  ]]
  )
  eq(true, missing)
end

T["editable hover opens a real buffer and falls back for other hovers"] = function()
  local files = h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[[target#Heading]]\nplain text",
    ["target.md"] = "# Title\n\n## Heading\nBody",
  })
  child.lua [[Obsidian.opts.lsp.hover.editor = true]]
  child.cmd("edit " .. files["source.md"])
  child.api.nvim_win_set_cursor(0, { 1, 2 })
  child.lua [[
    assert(vim.fn.maparg("K", "n", false, true).desc == "Obsidian hover editor")
    _G.source_win = vim.api.nvim_get_current_win()
    require("obsidian.lsp.hover_editor").hover()
  ]]
  h.child_wait(child, "return #vim.api.nvim_list_wins() > 1", { desc = "editable hover" })
  child.lua [[
    local win = vim.api.nvim_list_wins()[2]
    local buf = vim.api.nvim_win_get_buf(win)
    assert(vim.api.nvim_buf_get_name(buf):match("target%.md$"))
    assert(vim.api.nvim_win_get_cursor(win)[1] == 3)
    require("obsidian.lsp.hover_editor").hover()
    assert(vim.api.nvim_get_current_win() == win)
    vim.api.nvim_buf_set_lines(buf, -1, -1, false, { "edited" })
    vim.cmd.write()
    vim.api.nvim_win_close(win, false)
    assert(vim.api.nvim_get_current_win() == _G.source_win)
    vim.api.nvim_win_set_cursor(0, { 2, 1 })
    vim.lsp.buf.hover = function() _G.fallback_called = true end
    require("obsidian.lsp.hover_editor").hover()
    assert(_G.fallback_called)
  ]]
  local saved = child.fn.readfile(files["target.md"])
  eq("edited", saved[#saved])
end

T["editable hover ignores stale asynchronous resolutions"] = function()
  local files = h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[[target]]\nother",
    ["target.md"] = "Target",
  })
  child.cmd("edit " .. files["source.md"])
  child.lua [[
    local target = require("obsidian.lsp.note_target")
    local original = target.resolve
    target.resolve = function(_, _, _, _, cb) _G.resolve_hover = cb end
    vim.api.nvim_win_set_cursor(0, { 1, 2 })
    require("obsidian.lsp.hover_editor").hover()
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    _G.resolve_hover(require("obsidian.note").from_file(vim.fn.expand("%:p")))
    target.resolve = original
    assert(#vim.api.nvim_list_wins() == 1, "stale hover opened a window")
  ]]
end

return T
