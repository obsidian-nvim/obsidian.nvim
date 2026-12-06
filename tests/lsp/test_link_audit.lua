local h = dofile "tests/helpers.lua"
local T, child = h.child_vault()
local eq = MiniTest.expect.equality

T["explicit link audit checks targets, not future notes or examples"] = function()
  local files = h.child_mock_vault_contents(child, {
    ["source.md"] = table.concat({
      "[[Yet unwritten]]",
      "![[missing.png]]",
      "[[Shared]]",
      "![[Book#Missing]]",
      "![[Book#Real]]",
      "[remote](https://example.com/image.png)",
      "`![[no.jpg]]`",
      "%% ![[no.jpg]] %%",
      "![[actual.png]]",
    }, "\n"),
    ["Book.md"] = "# Real",
    ["a/Shared.md"] = "# First",
    ["b/Shared.md"] = "# Second",
    ["assets/actual.png"] = "",
  })
  child.cmd("edit " .. files["source.md"])
  child.lua [[_G.source_win = vim.api.nvim_get_current_win()]]
  child.cmd "Obsidian check links"
  h.child_wait(child, [[return vim.fn.getloclist(_G.source_win, {title=0}).title == 'Obsidian: outgoing link audit']])
  local findings = child.lua_get "vim.fn.getloclist(_G.source_win)"
  eq(3, #findings)
  eq({ 2, 3, 4 }, { findings[1].lnum, findings[2].lnum, findings[3].lnum })
  eq(true, findings[1].text:find("missing.png", 1, true) ~= nil)
  eq(
    true,
    findings[2].text:find("a/Shared.md", 1, true) ~= nil and findings[2].text:find("b/Shared.md", 1, true) ~= nil
  )
  eq(true, findings[3].text:find("fragment", 1, true) ~= nil)
end

T["changed source discards pending audit instead of publishing stale locations"] = function()
  local files = h.child_mock_vault_contents(child, { ["draft.md"] = "![[missing]]" })
  child.cmd("edit " .. files["draft.md"])
  child.lua [[
    local pending
    require('obsidian.search').resolve_note_async = function(_, cb) pending = cb end
    vim.cmd('Obsidian check links')
    assert(pending)
    vim.api.nvim_buf_set_lines(0, 0, -1, false, {'corrected'})
    pending({})
  ]]
  eq({}, child.lua_get "vim.fn.getloclist(0)")
end

return T
