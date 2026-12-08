local new_set, eq = MiniTest.new_set, MiniTest.expect.equality
local h = dofile "tests/helpers.lua"

local T, child = h.child_vault {
  pre_case = [[M = require"obsidian.api"]],
}

T["state"] = new_set()

T["state"]["should expose picker module for backwards compatibility"] = function()
  eq(true, child.lua [[return Obsidian["picker"] == require("obsidian.picker")]])
end

T["state"]["should keep the legacy note predicate as an alias"] = function()
  eq(true, child.lua [[return M.path_is_note == require("obsidian.filetypes").is_note]])
end

T["state"]["derives the legacy buf_dir from the current note without storing it"] = function()
  local files = h.mock_vault_contents(child.Obsidian.dir, { ["sub/note.md"] = "# Note" })
  child.cmd("edit " .. files["sub/note.md"])
  eq(true, child.lua_get [[Obsidian.buf_dir == Obsidian.dir / "sub"]])
  eq(false, child.lua [[return pcall(function() Obsidian.buf_dir = Obsidian.dir end)]])
  child.cmd "enew!"
  eq(true, child.lua_get [[Obsidian.buf_dir == nil]])
end

T["workspace resolution"] = new_set()

T["workspace resolution"]["should recognize note extensions only inside the vault and outside templates"] = function()
  eq(
    { true, true, false, false, false, false, false },
    child.lua [[
      local is_note = require("obsidian.filetypes").is_note
      local root = Obsidian.workspace.root
      return {
        is_note(root / "draft.qmd"),
        is_note(tostring(root / "draft.markdown")),
        is_note(root / "draft.MD"),
        is_note(root / "draft.Qmd"),
        is_note(root / "templates" / "draft.md"),
        is_note(tostring(root) .. "-other/draft.md"),
        is_note(root / "image.png"),
      }
    ]]
  )
end

T["workspace resolution"]["should resolve non-note and nonexistent paths in the most specific workspace"] = function()
  local root = tostring(child.Obsidian.dir / "nested")
  eq(
    { root, root, "nested" },
    child.lua [[
    local Workspace = require "obsidian.workspace"
    local nested = Obsidian.dir / "nested"
    nested:mkdir()
    Obsidian.workspaces[#Obsidian.workspaces + 1] = Workspace.new {
      name = "nested",
      path = nested,
      strict = true,
    }
    return {
      Workspace.dir(tostring(nested / "attachment.png")),
      Workspace.dir(nested / "future" / "note.md"),
      M.resolve_workspace_dir(nested / "future" / "note.md").name,
    }
  ]]
  )
end

T["toggle_checkbox"] = new_set()

T["toggle_checkbox"]["should toggle between default states with - lists"] = function()
  child.api.nvim_buf_set_lines(0, 0, -1, false, { "- [ ] dummy" })
  eq("- [ ] dummy", child.api.nvim_get_current_line())
  child.lua [[M._toggle_checkbox()]]
  eq("- [x] dummy", child.api.nvim_get_current_line())
end

T["toggle_checkbox"]["should toggle between default states with * lists"] = function()
  child.api.nvim_buf_set_lines(0, 0, -1, false, { "* [ ] dummy" })
  child.lua [[M._toggle_checkbox()]]
  eq("* [x] dummy", child.api.nvim_get_current_line())
  child.lua [[M._toggle_checkbox()]]
  eq("* [ ] dummy", child.api.nvim_get_current_line())
end

T["toggle_checkbox"]["should toggle between default states with numbered lists with ."] = function()
  child.api.nvim_buf_set_lines(0, 0, -1, false, { "1. [ ] dummy" })
  child.lua [[M._toggle_checkbox()]]
  eq("1. [x] dummy", child.api.nvim_get_current_line())
  child.lua [[M._toggle_checkbox()]]
  eq("1. [ ] dummy", child.api.nvim_get_current_line())
end

T["toggle_checkbox"]["should toggle between default states with numbered lists with )"] = function()
  child.api.nvim_buf_set_lines(0, 0, -1, false, { "1) [ ] dummy" })
  child.lua [[M._toggle_checkbox()]]
  eq("1) [x] dummy", child.api.nvim_get_current_line())
  child.lua [[M._toggle_checkbox()]]
  eq("1) [ ] dummy", child.api.nvim_get_current_line())
end

T["toggle_checkbox"]["should use custom states if provided"] = function()
  local custom_states = { " ", "!", "x" }
  local toggle_expr = string.format([[M._toggle_checkbox(%s)]], vim.inspect(custom_states))
  child.api.nvim_buf_set_lines(0, 0, -1, false, { "- [ ] dummy" })
  child.lua(toggle_expr)
  eq("- [!] dummy", child.api.nvim_get_current_line())
  child.lua(toggle_expr)
  eq("- [x] dummy", child.api.nvim_get_current_line())
  child.lua(toggle_expr)
  eq("- [ ] dummy", child.api.nvim_get_current_line())
  child.lua(toggle_expr)
  eq("- [!] dummy", child.api.nvim_get_current_line())
end

T["toggle_checkbox"]["preserves text and spacing around multibyte markers"] = function()
  child.api.nvim_buf_set_lines(0, 0, -1, false, { "  1) [✓]\t正文", "- [✓]body", "-" })
  child.lua [[
    Obsidian.opts.checkbox.order = { "", "✓", "x" }
    M.toggle_checkbox(1, 3)
  ]]
  eq({ "  1) [x]\t正文", "- [x] body", "- [✓] " }, child.api.nvim_buf_get_lines(0, 0, -1, false))
end

T["toggle_checkbox"]["should rotate to list items when empty state is provided"] = function()
  local custom_states = { " ", "x", "" }
  local toggle_expr = string.format([[M._toggle_checkbox(%s)]], vim.inspect(custom_states))

  child.api.nvim_buf_set_lines(0, 0, -1, false, { "- [ ] dummy" })
  child.lua(toggle_expr)
  eq("- [x] dummy", child.api.nvim_get_current_line())
  child.lua(toggle_expr)
  eq("- dummy", child.api.nvim_get_current_line())
  child.lua(toggle_expr)
  eq("- [ ] dummy", child.api.nvim_get_current_line())

  child.api.nvim_buf_set_lines(0, 0, -1, false, { "1. [ ] dummy" })
  child.lua(toggle_expr)
  eq("1. [x] dummy", child.api.nvim_get_current_line())
  child.lua(toggle_expr)
  eq("1. dummy", child.api.nvim_get_current_line())
  child.lua(toggle_expr)
  eq("1. [ ] dummy", child.api.nvim_get_current_line())
end

T["toggle_checkbox"]["should add a checkbox to list items without one"] = function()
  local custom_states = { " ", "x", "" }
  local toggle_expr = string.format([[M._toggle_checkbox(%s)]], vim.inspect(custom_states))

  child.api.nvim_buf_set_lines(0, 0, -1, false, { "- dummy" })
  child.lua(toggle_expr)
  eq("- [ ] dummy", child.api.nvim_get_current_line())

  child.api.nvim_buf_set_lines(0, 0, -1, false, { "1. dummy" })
  child.lua(toggle_expr)
  eq("1. [ ] dummy", child.api.nvim_get_current_line())

  child.api.nvim_buf_set_lines(0, 0, -1, false, { "* dummy" })
  child.lua(toggle_expr)
  eq("* [ ] dummy", child.api.nvim_get_current_line())
end

T["cursor_link"] = function()
  --                                               0    5    10   15   20   25   30   35   40    45  50   55
  --                                               |    |    |    |    |    |    |    |    |    |    |    |
  child.api.nvim_buf_set_lines(0, 0, -1, false, { "The [other](link/file.md) plus [[another/file.md|yet]] there" })

  local link1 = "[other](link/file.md)"
  local link2 = "[[another/file.md|yet]]"

  local tests = {
    { cur_col = 4, link = link1, t = "markdown" },
    { cur_col = 6, link = link1, t = "markdown" },
    { cur_col = 24, link = link1, t = "markdown" },
    { cur_col = 31, link = link2, t = "wiki" },
    { cur_col = 39, link = link2, t = "wiki" },
    { cur_col = 53, link = link2, t = "wiki" },
  }
  for _, test in ipairs(tests) do
    child.api.nvim_win_set_cursor(0, { 1, test.cur_col })
    local link, t = unpack(child.lua_get [[{ M.cursor_link() }]])
    eq(test.link, link)
    eq(test.t, t)
  end
end

T["cursor_link detects links in frontmatter"] = function()
  child.api.nvim_buf_set_lines(0, 0, -1, false, {
    "---",
    "isPartOf:",
    '  - "[Something](20260518150627.md)"',
    "---",
  })
  child.api.nvim_win_set_cursor(0, { 3, 8 })

  local link, link_type = unpack(child.lua_get [[{ M.cursor_link() }]])
  eq("[Something](20260518150627.md)", link)
  eq("markdown", link_type)
end

T["cursor_tag"] = new_set()

T["cursor_tag"]["should detect inline tags"] = function()
  --                                               0    5    10   15   20   25
  --                                               |    |    |    |    |    |
  child.api.nvim_buf_set_lines(0, 0, -1, false, { "- [ ] Do the dishes #TODO " })

  local tests = {
    { cur_col = 0, res = vim.NIL },
    { cur_col = 19, res = vim.NIL },
    { cur_col = 20, res = "TODO" },
    { cur_col = 24, res = "TODO" },
    { cur_col = 25, res = vim.NIL },
  }

  for _, test in ipairs(tests) do
    child.api.nvim_win_set_cursor(0, { 1, test.cur_col })
    local tag = child.lua [[return M.cursor_tag()]]
    eq(test.res, tag)
  end
end

T["cursor_tag"]["should detect inline tags in frontmatter"] = function()
  child.api.nvim_buf_set_lines(0, 0, -1, false, {
    "---",
    "related: #project",
    "---",
  })
  child.api.nvim_win_set_cursor(0, { 2, 12 })
  eq("project", child.lua_get [[M.cursor_tag()]])
end

T["cursor_tag"]["should detect tags in frontmatter list"] = function()
  local lines = vim.split(
    [[
---
id: test-note
tags:
   - project
   - important
   - nested/tag
---
# Content
    ]],
    "\n",
    true
  )
  child.api.nvim_buf_set_lines(0, 0, -1, false, lines)

  -- Test cursor on "project" tag
  child.api.nvim_win_set_cursor(0, { 4, 5 }) -- Line 4: "  - project"
  local tag = child.lua [[return M.cursor_tag()]]
  eq("project", tag)

  -- Test cursor on "important" tag
  child.api.nvim_win_set_cursor(0, { 5, 5 }) -- Line 5: "  - important"
  tag = child.lua [[return M.cursor_tag()]]
  eq("important", tag)

  -- Test cursor on "nested/tag" tag
  child.api.nvim_win_set_cursor(0, { 6, 5 }) -- Line 6: "  - nested/tag"
  tag = child.lua [[return M.cursor_tag()]]
  eq("nested/tag", tag)
end

T["cursor_tag"]["should not detect non-tags in frontmatter"] = function()
  local lines = vim.split(
    [[
 ---
 id: test-note
 title: My Title
 other: value
 tags:
   - real-tag
 ---

 # Content]],
    "\n",
    true
  )
  child.api.nvim_buf_set_lines(0, 0, -1, false, lines)
  child.api.nvim_win_set_cursor(0, { 3, 5 }) -- Line 3: "title: My Title"
  local tag = child.lua [[return M.cursor_tag()]]
  eq(vim.NIL, tag)

  -- Test cursor on non-tag value
  child.api.nvim_win_set_cursor(0, { 4, 5 }) -- Line 4: "other: value"
  tag = child.lua [[return M.cursor_tag()]]
  eq(vim.NIL, tag)
end

T["cursor_heading"] = function()
  child.api.nvim_buf_set_lines(0, 0, -1, false, { "# Hello", "world" })
  child.api.nvim_win_set_cursor(0, { 1, 0 })
  eq("Hello", child.lua([[return M.cursor_heading()]]).header)
  eq("#hello", child.lua([[return M.cursor_heading()]]).anchor)
  eq(1, child.lua([[return M.cursor_heading()]]).level)
  child.api.nvim_win_set_cursor(0, { 2, 0 })
  eq(vim.NIL, child.lua [[return M.cursor_heading()]])
end

T["open_note"] = new_set()

T["open_note"]["should blink quickfix-style ranges"] = function()
  local result = child.lua [[
    local path = tostring(Obsidian.dir / "blink.md")
    vim.fn.writefile({ "# Heading", "body" }, path)
    local bufnr = M.open_note({ filename = path, lnum = 1, col = 1, end_lnum = 2, end_col = 5 })
    local blinked = false
    for name, ns in pairs(vim.api.nvim_get_namespaces()) do
      if name:match("^obsidian_blink_") and #vim.api.nvim_buf_get_extmarks(bufnr, ns, 0, -1, {}) > 0 then
        blinked = true
      end
    end
    return { vim.api.nvim_buf_get_name(bufnr), vim.api.nvim_win_get_cursor(0), blinked }
  ]]

  eq(tostring(child.Obsidian.dir / "blink.md"), result[1])
  eq({ 1, 0 }, result[2])
  eq(true, result[3])
end

T["blink handles the exclusive EOF sentinel without mutating the range"] = function()
  local result = child.lua [[
    local Range = require "obsidian.range"
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "first", "élast" })
    local range = Range.new(0, 0, 2, 0)
    M.blink(range, buf, { timeout = 30 })
    local mark, namespace
    for name, ns in pairs(vim.api.nvim_get_namespaces()) do
      if name:match("^obsidian_blink_") then
        local marks = vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })
        if #marks > 0 then
          mark, namespace = marks[1], ns
          break
        end
      end
    end
    assert(mark, "expected a highlight in the supplied buffer")
    local cleared = vim.wait(1000, function()
      return #vim.api.nvim_buf_get_extmarks(buf, namespace, 0, -1, {}) == 0
    end, 5)
    M.blink(Range.new(2, 0, 2, 0), buf)
    vim.api.nvim_buf_delete(buf, { force = true })
    return { mark[4].end_row, mark[4].end_col, range.end_row, range.end_col, cleared }
  ]]
  eq(result, { 1, 6, 2, 0, true })
end

T["toggle checkbox checks every target marker against exclusions"] = function()
  child.api.nvim_buf_set_lines(0, 0, -1, false, {
    "```",
    "- [ ] fenced",
    "```",
    "%% - [ ] commented %%",
    "- [ ] visible",
  })
  child.lua [[Obsidian.opts.checkbox.order = { " ", "x" }; M.toggle_checkbox(1, 5)]]
  eq({
    "```",
    "- [ ] fenced",
    "```",
    "%% - [ ] commented %%",
    "- [x] visible",
  }, child.api.nvim_buf_get_lines(0, 0, -1, false))
end

T["cursor syntax ignores excluded regions and keeps adjacent prose"] = function()
  child.api.nvim_buf_set_lines(0, 0, -1, false, {
    "---",
    "property: '#yaml'",
    "---",
    "```",
    "#fake [[hidden]] - [ ] task",
    "```",
    "#visible <!-- #hidden --> #after",
    "`[[coded]] #coded` [[shown]]",
  })

  child.api.nvim_win_set_cursor(0, { 5, 1 })
  eq(vim.NIL, child.lua_get [[M.cursor_tag()]])
  eq(vim.NIL, child.lua_get [[M.cursor_link()]])
  eq(false, child.lua_get [[M.cursor_checkbox()]])
  eq(vim.NIL, child.lua_get [[M.cursor_heading()]])

  child.api.nvim_win_set_cursor(0, { 7, 1 })
  eq("visible", child.lua_get [[M.cursor_tag()]])
  child.api.nvim_win_set_cursor(0, { 7, 17 })
  eq(vim.NIL, child.lua_get [[M.cursor_tag()]])
  child.api.nvim_win_set_cursor(0, { 7, 29 })
  eq("after", child.lua_get [[M.cursor_tag()]])

  child.api.nvim_win_set_cursor(0, { 8, 3 })
  eq(vim.NIL, child.lua_get [[M.cursor_link()]])
  child.api.nvim_win_set_cursor(0, { 8, 23 })
  eq("[[shown]]", child.lua_get [[M.cursor_link()]])
end

return T
