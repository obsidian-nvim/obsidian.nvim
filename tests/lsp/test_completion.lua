local h = dofile "tests/helpers.lua"
local T, child = h.child_vault()
local eq = MiniTest.expect.equality

local function run_completion(line, character)
  return h.child_await(
    child,
    string.format(
      [[
        local handler = require "obsidian.lsp.handlers.completion"
        handler({
          textDocument = { uri = require("obsidian.compat").uri.from_buf(0) },
          position = { line = %d, character = %d },
        }, function(_, res)
          done(res)
        end)
      ]],
      line,
      character
    ),
    { desc = "completion response", timeout = 2000 }
  )
end

local function accept_completion(item)
  child.lua(([[
    local item = %s
    vim.lsp.util.apply_text_edits({ item.textEdit }, vim.api.nvim_get_current_buf(), "utf-8")
    if item.command then
      local err = require("obsidian.lsp.commands").execute(item.command)
      assert(not err, err and err.message)
    end
  ]]):format(vim.inspect(item)))
end

local function run_resolve(item)
  return h.child_await(
    child,
    string.format(
      [[
        local handler = require "obsidian.lsp.handlers.completion_resolve"
        handler(%s, function(_, res)
          done(res)
        end)
      ]],
      vim.inspect(item)
    ),
    { desc = "resolve response", timeout = 2000 }
  )
end

T["refs"] = MiniTest.new_set()

T["refs"]["can_complete should handle wiki links with text"] = function()
  local completion = require "obsidian.completion.refs"

  local before = "simple text [[foo"
  local request = {
    cursor_before_line = before,
    cursor_after_line = "",
    character = string.len(before),
  }

  local can_complete, search, insert_start, insert_end, _ = completion.can_complete(request)
  eq(true, can_complete)
  eq("foo", search)
  eq(12, insert_start)
  eq(17, insert_end)
end

T["refs"]["can_complete should handle wiki links with preceding Unicode text"] = function()
  local completion = require "obsidian.completion.refs"

  local before = "Unicode text ű [[foo"
  local request = {
    cursor_before_line = before,
    cursor_after_line = "",
    character = string.len(before),
  }

  local can_complete, search, insert_start, insert_end, _ = completion.can_complete(request)
  eq(true, can_complete)
  eq("foo", search)
  eq(16, insert_start)
  eq(21, insert_end)
end

T["refs"]["heading_search recognizes vault heading syntax"] = function()
  local completion = require "obsidian.completion.refs"

  eq("HTTP", completion.heading_search "## HTTP")
  eq("", completion.heading_search "##")
  eq(nil, completion.heading_search "target#HTTP")
end

T["tags"] = MiniTest.new_set()

T["tags"]["find_tags_start should accept in-progress prefixes"] = function()
  local completion = require "obsidian.completion.tags"

  eq("202", completion.find_tags_start "#202")
  eq("abc", completion.find_tags_start "#abc")
  eq("foo", completion.find_tags_start "(#foo")
end

T["footnotes"] = MiniTest.new_set()

T["footnotes"]["can_complete should handle footnote triggers"] = function()
  local completion = require "obsidian.completion.footnotes"

  local before = "some claim[^fo"
  local request = {
    cursor_before_line = before,
    cursor_after_line = "",
    character = string.len(before),
  }

  local can_complete, term, insert_start, insert_end = completion.can_complete(request)
  eq(true, can_complete)
  eq("fo", term)
  eq(10, insert_start)
  eq(14, insert_end)
end

T["footnotes"]["can_complete should consume a trailing closing bracket"] = function()
  local completion = require "obsidian.completion.footnotes"

  local before = "some claim[^fo"
  local request = {
    cursor_before_line = before,
    cursor_after_line = "]",
    character = string.len(before),
  }

  local can_complete, term, insert_start, insert_end = completion.can_complete(request)
  eq(true, can_complete)
  eq("fo", term)
  eq(10, insert_start)
  eq(15, insert_end)
end

T["footnotes"]["can_complete should not trigger on wiki block links"] = function()
  local completion = require "obsidian.completion.footnotes"

  local before = "[[^block"
  local request = {
    cursor_before_line = before,
    cursor_after_line = "",
    character = string.len(before),
  }

  eq(false, completion.can_complete(request))
end

T["completion"] = MiniTest.new_set()

local function property_items(row, col)
  local items = {}
  for _, item in ipairs(run_completion(row, col).items) do
    if item.kind == vim.lsp.protocol.CompletionItemKind.Property then
      assert(not items[item.label], "duplicate property key: " .. item.label)
      items[item.label] = item
    end
  end
  return items
end

for _, backend in ipairs { "scan", "cache" } do
  T["completion"][backend .. ": completes property keys against the live frontmatter"] = function()
    h.mock_vault_contents(child.Obsidian.dir, {
      ["sample.md"] = "---\nstatus: ready\nproject: test\ntags: [one]\n---",
      ["editing.md"] = "---\n---",
    })
    child.cmd("edit " .. tostring(child.Obsidian.dir / "editing.md"))
    if backend == "cache" then
      h.child_setup_cache(child)
    end
    child.lua [[
      local search = require "obsidian.search"
      local find = search.find_notes_async
      _G.scan_count = 0
      search.find_notes_async = function(...)
        _G.scan_count = _G.scan_count + 1
        return find(...)
      end
    ]]
    child.api.nvim_buf_set_lines(0, 1, 1, false, { "stale: keep # comment", '"project": unsaved' })
    local items = property_items(1, 2)
    eq(nil, items.project)
    accept_completion(assert(items.status, "expected a vault key before the colon"))
    eq({ "status: keep # comment" }, child.api.nvim_buf_get_lines(0, 1, 2, false))

    child.api.nvim_buf_set_lines(0, 1, 2, false, { "" })
    items = property_items(1, 0)
    eq("aliases: ", items.aliases.textEdit.newText)
    accept_completion(assert(items.status, "expected a vault key on a blank line"))
    eq({ "status: " }, child.api.nvim_buf_get_lines(0, 1, 2, false))
    eq(backend == "scan" and 1 or 0, child.lua_get "_G.scan_count")

    child.lua [[
      local path = tostring(Obsidian.dir / "sample.md")
      vim.fn.writefile({ "---", "priority: high", "---" }, path)
      require("obsidian.lsp.handlers.did_change_watched_files") {
        changes = { { uri = require("obsidian.compat").uri.from_fname(path), type = vim.lsp.protocol.FileChangeType.Changed } },
      }
    ]]
    items = property_items(1, 2)
    eq(nil, items.status)
    eq("priority", items.priority.label)
  end
end

T["completion"]["replaces a partial Unicode key without consuming the value or its spacing"] = function()
  h.child_mock_vault_contents(child, {
    ["sample.md"] = "---\ntítulo.curto: test\n---",
    ["editing.md"] = "---\ntítuloo  : done # keep\n---",
  })
  child.cmd("edit " .. tostring(child.Obsidian.dir / "editing.md"))
  accept_completion(property_items(1, #"tít")["título.curto"])
  eq({ "título.curto  : done # keep" }, child.api.nvim_buf_get_lines(0, 1, 2, false))
end

T["completion"]["refreshes property keys in the buffer's vault while another vault is selected"] = function()
  h.child_mock_vault_contents(child, { ["selected.md"] = "---\nother: selected\n---" })
  child.lua [[
    local Workspace = require "obsidian.workspace"
    local selected = Workspace.current()
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
    table.insert(Workspace.list(), Workspace.new { path = dir, strict = true })
    vim.fn.writefile({ "---", "local_key: test", "---" }, dir .. "/sample.md")
    vim.fn.writefile({ "---", "", "---" }, dir .. "/editing.md")
    vim.cmd.edit(dir .. "/editing.md")
    Workspace.set(selected)
  ]]
  h.child_setup_cache(child)
  local items = property_items(1, 0)
  eq(nil, items.other)
  eq("local_key: ", items.local_key.textEdit.newText)
  child.lua [[
    local path = vim.fn.expand("%:p:h") .. "/sample.md"
    vim.fn.writefile({ "---", "updated: test", "---" }, path)
    require("obsidian.lsp.watchfiles").handle { { path = path, type = "changed" } }
  ]]
  items = property_items(1, 0)
  eq(nil, items.local_key)
  eq("updated: ", items.updated.textEdit.newText)
end

T["completion"]["does not offer keys in values, indented lines, comments, delimiters or Markdown"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["editing.md"] = "---\nstatus: work\nouter:\n  nested\n# comment\n- list item\n---\nstatus",
  })
  child.cmd("edit " .. tostring(child.Obsidian.dir / "editing.md"))
  for _, pos in ipairs { { 0, 0 }, { 1, 10 }, { 3, 4 }, { 4, 3 }, { 5, 3 }, { 6, 0 }, { 7, 2 } } do
    eq({}, property_items(pos[1], pos[2]))
  end
end

local function value_items(row, col)
  local items = {}
  for _, item in ipairs(run_completion(row, col).items) do
    if item.kind == vim.lsp.protocol.CompletionItemKind.Value then
      local text = item.textEdit.newText
      assert(not items[text], "duplicate property value: " .. text)
      items[text] = item
    end
  end
  return items
end

for _, backend in ipairs { "scan", "cache" } do
  T["completion"][backend .. ": keys and typed values share a vault snapshot"] = function()
    h.child_mock_vault_contents(child, {
      ["a.md"] = "---\nstatus: in progress\nflag: false\npriority: 3\n---",
      ["b.md"] = '---\nstatus: done\nflag: "false"\npriority: "03"\n---',
      ["editing.md"] = "---\n\n---",
    })
    child.cmd("edit " .. tostring(child.Obsidian.dir / "editing.md"))
    if backend == "cache" then
      h.child_setup_cache(child)
    end
    accept_completion(property_items(1, 0).status)
    child.lua [[
      require("obsidian.search").find_notes_async = function() error("unexpected second scan") end
    ]]
    local values = value_items(1, #"status: ")
    eq("done", values.done.label)
    eq(nil, values["false"])
    child.api.nvim_buf_set_lines(0, 1, 2, false, { "status:  índex   # keep", "flag:", "priority: " })
    accept_completion(value_items(1, #"status:  í")['"in progress"'])
    eq({ 'status:  "in progress"   # keep' }, child.api.nvim_buf_get_lines(0, 1, 2, false))
    values = value_items(2, #"flag:")
    eq(" false", values[" false"].textEdit.newText)
    accept_completion(values[' "false"'])
    eq({ 'flag: "false"' }, child.api.nvim_buf_get_lines(0, 2, 3, false))
    values = value_items(3, #"priority: ")
    eq("3", values["3"].label)
    eq("03", values['"03"'].label)
  end
end

T["completion"]["replaces only the current list item and skips values already present"] = function()
  h.child_mock_vault_contents(child, {
    ["sample.md"] = '---\ncolors: [red, red, blue, green, "a,b"]\n---',
    ["editing.md"] = "---\ncolors:\n  - red\n  - \n  - blue\n---",
  })
  child.cmd("edit " .. tostring(child.Obsidian.dir / "editing.md"))
  local values = value_items(3, #"  - ")
  eq(nil, values.red)
  eq(nil, values.blue)
  accept_completion(values.green)
  eq({ "  - green" }, child.api.nvim_buf_get_lines(0, 3, 4, false))
  child.api.nvim_buf_set_lines(0, 1, 5, false, { "colors: [red, grn, blue] # keep" })
  values = value_items(1, #"colors: [red, gr")
  eq(nil, values.red)
  eq(nil, values.blue)
  accept_completion(values['"a,b"'])
  eq({ 'colors: [red, "a,b", blue] # keep' }, child.api.nvim_buf_get_lines(0, 1, 2, false))
  child.api.nvim_buf_set_lines(0, 1, 2, false, { "colors: [red, ]" })
  accept_completion(value_items(1, #"colors: [red, ").green)
  eq({ "colors: [red, green]" }, child.api.nvim_buf_get_lines(0, 1, 2, false))
end

T["completion"]["wraps a bare alias as a YAML list without nesting existing lists"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["sample.md"] = '---\naliases: ["Smith,John", Jane]\ncolors: [blue]\n---',
    ["editing.md"] = "---\naliases: Sm # keep\ncolors: bl\n---",
  })
  child.cmd("edit " .. tostring(child.Obsidian.dir / "editing.md"))
  accept_completion(value_items(1, #"aliases: Sm")['[ "Smith,John" ]'])
  local line = child.api.nvim_buf_get_lines(0, 1, 2, false)[1]
  eq('aliases: [ "Smith,John" ] # keep', line)
  eq({ "Smith,John" }, require("obsidian.yaml").loads(line).aliases)
  eq("blue", value_items(2, #"colors: bl").blue.textEdit.newText)
  child.api.nvim_buf_set_lines(0, 1, 2, false, { "aliases: [other, ]" })
  accept_completion(value_items(1, #"aliases: [other, ").Jane)
  eq("aliases: [other, Jane]", child.api.nvim_buf_get_lines(0, 1, 2, false)[1])
  child.api.nvim_buf_set_lines(0, 1, 2, false, { "aliases:", "  - " })
  accept_completion(value_items(2, #"  - ").Jane)
  eq("  - Jane", child.api.nvim_buf_get_lines(0, 2, 3, false)[1])
end

T["completion"]["offers frontmatter values immediately but keeps the Markdown tag threshold"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["sample.md"] = "---\nstatus: done\ncolors: [blue]\n---\n#task",
    ["editing.md"] = "---\nstatus:\ncolors:\n- \n---\n#ta",
  })
  child.cmd("edit " .. tostring(child.Obsidian.dir / "editing.md"))
  child.lua [[Obsidian.opts.completion.min_chars = 10]]
  eq("done", value_items(1, #"status:")[" done"].label)
  eq("blue", value_items(3, #"- ").blue.label)
  eq({}, run_completion(5, #"#ta").items)
end

T["completion"]["leaves IDs, comments, nested YAML, block strings and Markdown alone"] = function()
  h.child_mock_vault_contents(child, {
    ["sample.md"] = "---\nstatus: done\nid: example\ntags: [task]\n---",
    ["editing.md"] = "---\nid: x\ntags: task # text\nstatus: a # text\nouter:\n  status: a\nstatus: |\n  - abc\n---\nstatus: a",
  })
  child.cmd("edit " .. tostring(child.Obsidian.dir / "editing.md"))
  for _, row in ipairs { 1, 2, 3, 5, 6, 7, 9 } do
    eq({}, run_completion(row, #child.api.nvim_buf_get_lines(0, row, row + 1, false)[1]).items)
  end
end

T["completion"]["triggers on [^ with new footnote first, then numeric order"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["test.md"] = "claim[^\n\n[^10]: tenth\n[^1]: https://neovim.io\n[^2]: second",
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "test.md"))
  child.api.nvim_win_set_cursor(0, { 1, 7 })

  local result = run_completion(0, 7)
  eq("table", type(result))

  ---@type lsp.CompletionItem[]
  local fn_items = vim.tbl_filter(function(item)
    return item.filterText and vim.startswith(item.filterText, "[^")
  end, result.items or {})
  table.sort(fn_items, function(a, b)
    return a.sortText < b.sortText
  end)

  -- New footnote with the next free numeric id comes first.
  eq("[^11]: New footnote", fn_items[1].label)
  eq("[^11]", fn_items[1].textEdit.newText)
  eq("11", fn_items[1].command.arguments[1])
  eq(nil, fn_items[1].documentation)
  eq(child.api.nvim_get_current_buf(), fn_items[1].command.arguments[2])
  eq({ 1, 9 }, fn_items[1].command.arguments[3])

  -- Then existing footnotes in numeric order.
  eq("[^1]: https://neovim.io", fn_items[2].label)
  eq(nil, fn_items[2].documentation)
  eq(5, fn_items[2].textEdit.range.start.character)
  eq("[^2]: second", fn_items[3].label)
  eq("[^10]: tenth", fn_items[4].label)
end

T["completion"]["truncates long footnote labels"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["test.md"] = "claim[^\n\n[^1]: " .. string.rep("x", 100),
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "test.md"))
  child.api.nvim_win_set_cursor(0, { 1, 7 })

  local result = run_completion(0, 7)
  local item = vim.iter(result.items or {}):find(function(candidate)
    return candidate.filterText == "[^1]"
  end)
  assert(item, "no existing footnote item found")
  eq(80, vim.fn.strchars(item.label))
  eq(true, vim.endswith(item.label, "…"))
  eq(nil, item.documentation)
end

T["completion"]["suggests [^2] when [^1] exists"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["test.md"] = "claim[^\n\n[^1]: https://neovim.io",
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "test.md"))
  child.api.nvim_win_set_cursor(0, { 1, 7 })

  local result = run_completion(0, 7)
  eq("table", type(result))

  local found = false
  for _, item in ipairs(result.items or {}) do
    if item.label == "[^2]: New footnote" then
      found = true
      eq("0", item.sortText)
      eq("2", item.command.arguments[1])
      break
    end
  end
  eq(true, found)
end

T["completion"]["offers create item for unresolved footnote"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["test.md"] = "claim[^new",
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "test.md"))
  child.api.nvim_win_set_cursor(0, { 1, 10 })

  local result = run_completion(0, 10)
  eq("table", type(result))

  ---@type lsp.CompletionItem|?
  local create_item
  for _, item in ipairs(result.items or {}) do
    if item.label == "[^new] (create)" then
      create_item = item
      break
    end
  end
  assert(create_item, "no create item found")
  eq("obsidian.footnote_new", create_item.command.command)
  eq("[^new]", create_item.textEdit.newText)
  eq("new", create_item.command.arguments[1])
  eq(child.api.nvim_get_current_buf(), create_item.command.arguments[2])
  eq({ 1, 10 }, create_item.command.arguments[3])
  eq(nil, create_item.documentation)

  -- Accepting the item should prompt, insert the definition, and restore the accepted ref cursor.
  child.api.nvim_win_set_cursor(0, { 1, 7 })
  child.lua [[
    vim.fn.input = function()
      return "the new footnote"
    end
  ]]
  accept_completion(create_item)
  local lines = child.api.nvim_buf_get_lines(0, 0, -1, false)
  eq("[^new]: the new footnote", lines[#lines])
  eq({ 1, 11 }, child.api.nvim_win_get_cursor(0))
end

T["completion"]["returns items for wiki link trigger"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["test.md"] = "[[ta",
    ["target.md"] = [==[
---
id: target
aliases: []
tags: []
---
Target note content
]==],
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "test.md"))
  child.api.nvim_win_set_cursor(0, { 1, 4 })

  local result = run_completion(0, 4)
  eq("table", type(result))
  eq(true, result.isIncomplete)

  -- Should find "target" note.
  local found = false
  for _, item in ipairs(result.items or {}) do
    if item.label and item.label:find "target" then
      found = true
      break
    end
  end
  eq(true, found)
end

T["completion"]["escapes the alias pipe inside a table row"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["test.md"] = "| a | b |\n| - | - |\n| [[ta | 1 |",
    ["target.md"] = "---\nid: target\naliases:\n  - Target alias\n---\nTarget note content\n",
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "test.md"))
  child.api.nvim_win_set_cursor(0, { 3, 6 })

  local result = run_completion(2, 6)
  local escaped = vim.tbl_filter(function(item)
    return item.textEdit and item.textEdit.newText:find("\\|", 1, true) ~= nil
  end, result.items or {})
  eq(true, #escaped > 0)
  for _, item in ipairs(result.items or {}) do
    if item.textEdit then
      eq(nil, item.textEdit.newText:gsub("\\|", ""):find("|", 1, true))
    end
  end
end

T["completion"]["returns all cached note references for client-side fuzzy filtering"] = function()
  child.fn.mkdir(tostring(child.Obsidian.dir / "templates"), "p")
  h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[[td",
    ["test-document.md"] = [==[
---
id: cached-id
aliases:
  - Friendly Target
---
# Cached Note Title

Cached note content
]==],
    ["unrelated.md"] = "Unrelated note content",
    ["templates/template.md"] = "Template content",
  })

  child.lua [[require("obsidian.cache").setup { enabled = true, backend = "memory" }]]
  h.child_wait(child, [[return require("obsidian.cache").is_ready()]], { desc = "cache ready" })
  child.lua [[
    require("obsidian.search").find_notes_async = function()
      error "filesystem note search should not run"
    end
  ]]

  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.api.nvim_win_set_cursor(0, { 1, 4 })
  local result = run_completion(0, 4)

  local path_item = vim.iter(result.items or {}):find(function(candidate)
    return candidate.textEdit and candidate.textEdit.newText == "[[test-document]]"
  end)
  assert(path_item, "cached filename candidate was missing")
  eq("[[test-document", path_item.filterText)

  -- The cached headings give the title without reading the note from disk.
  local resolved = run_resolve(path_item)
  eq(true, resolved.documentation.value:find("**title:** Cached Note Title", 1, true) ~= nil)
  eq(true, resolved.documentation.value:find("**id:** `cached-id`", 1, true) ~= nil)

  assert(
    vim.iter(result.items or {}):any(function(candidate)
      return candidate.textEdit and candidate.textEdit.newText == "[[test-document|cached-id]]"
    end),
    "cached ID candidate was missing"
  )
  assert(
    vim.iter(result.items or {}):any(function(candidate)
      return candidate.textEdit and candidate.textEdit.newText == "[[test-document|Friendly Target]]"
    end),
    "cached alias candidate was missing"
  )
  assert(
    vim.iter(result.items or {}):any(function(candidate)
      return candidate.textEdit and candidate.textEdit.newText == "[[unrelated]]"
    end),
    "server filtered an unrelated cached candidate"
  )
  assert(not vim.iter(result.items or {}):any(function(candidate)
    return candidate.textEdit and candidate.textEdit.newText:find("template", 1, true)
  end), "cached template was offered as a note reference")

  local completeopt = vim.o.completeopt
  if not completeopt:find("fuzzy", 1, true) then
    vim.o.completeopt = completeopt .. ",fuzzy"
  end
  local builtin_items = vim.lsp.completion._lsp_to_complete_items(result, "[[td")
  vim.o.completeopt = completeopt
  assert(
    vim.iter(builtin_items):any(function(candidate)
      return candidate.abbr == path_item.label
    end),
    "Neovim builtin fuzzy completion filtered out the cached candidate"
  )
end

local function warm_references()
  h.child_await(
    child,
    [[
    require("obsidian.search.reference_index").get(tostring(Obsidian.dir), { unresolved = true }, function()
      done(true)
    end)
  ]]
  )
end

T["completion"]["includes attachments and unresolved targets independently of quick switch"] = function()
  h.child_mock_vault_contents(child, {
    ["source.md"] = "[[pi]]",
    ["links.md"] = "[[Picture]] ![[pic-missing.jpg]]",
    ["pic.png"] = "",
  })
  h.child_setup_cache(child)
  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.lua [[
    Obsidian.opts.quick_switch.show_existing_only = true
    Obsidian.opts.quick_switch.show_attachments = false
  ]]
  warm_references()
  local seen = {}
  for _, item in ipairs(run_completion(0, 4).items) do
    if item.detail then
      seen[item.detail] = true
    end
  end
  eq(true, seen["Attachment"])
  eq(true, seen["Unresolved link"])
  eq(true, seen["Unresolved attachment"])
end

for _, backend in ipairs { "disabled", "memory" } do
  T["completion"]["attachment links and embeds use the same inventory (cache " .. backend .. ")"] = function()
    h.child_mock_vault_contents(child, {
      ["source.md"] = "![[pi]]",
      ["media/pic.PNG"] = "",
      ["links.md"] = "![[pic-missing.jpg]]",
    })
    h.child_setup_cache(child, { enabled = backend == "memory", backend = "memory" })
    child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
    child.lua [[Obsidian.opts.link.format = "shortest"]]
    local function find(result, detail)
      return vim.iter(result.items):find(function(item)
        return item.detail == detail
      end)
    end
    local first = run_completion(0, 5)
    eq(true, first.isIncomplete)
    eq(nil, find(first, "Unresolved attachment"))
    local image = assert(find(first, "Attachment"))
    eq(nil, image.command)
    accept_completion(image)
    eq({ "![[pic.PNG]]" }, child.api.nvim_buf_get_lines(0, 0, -1, false))
    warm_references()
    child.api.nvim_buf_set_lines(0, 0, -1, false, { "[[pi]]" })
    local warm = run_completion(0, 4)
    eq("[[pic.PNG]]", find(warm, "Attachment").textEdit.newText)
    local missing = assert(find(warm, "Unresolved attachment"))
    eq("[[pic-missing.jpg]]", missing.textEdit.newText)
    eq(nil, missing.command)
    eq(nil, missing.documentation)
    eq("links.md:1:1\n\n```markdown\n![[pic-missing.jpg]]\n```", run_resolve(missing).documentation.value)
  end

  T["completion"]["shares unresolved note targets with quick switch (cache " .. backend .. ")"] = function()
    h.child_mock_vault_contents(child, {
      ["source.md"] = "[[mi]]",
      ["sub/links.md"] = "[[./Missing Note|label]]\n[other](./Missing%20Note.md#section)\n![[Missing.png]]\n[[source]]\n`[[Code]]`\n[[#local]]\n[external](https://example.org)",
    })
    h.child_setup_cache(child, { enabled = backend == "memory", backend = "memory" })
    child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
    child.lua [[Obsidian.opts.completion.create_new = false]]

    local function missing_items()
      return vim.tbl_filter(function(item)
        return item.detail == "Unresolved link"
      end, run_completion(0, 4).items)
    end

    warm_references()
    local items = missing_items()
    eq(1, #items)
    eq("[[./sub/Missing Note]]", items[1].textEdit.newText)
    eq({ start = { line = 0, character = 0 }, ["end"] = { line = 0, character = 6 } }, items[1].textEdit.range)
    eq(nil, items[1].command)

    -- Both consumers use the same warm index. The current, auto-paired link
    -- is visible in the picker, but isn't a completion for itself.
    eq(nil, items[1].documentation)
    local preview = child.lua [[
      local search = require "obsidian.search"
      local original = search.find_async
      search.find_async = function() error "unexpected rescan" end
      local preview
      require("obsidian.picker").select = function(entries, opts)
        for _, entry in ipairs(entries) do
          if entry.text == "Missing Note" then
            local buf = opts.preview_item(entry).buf
            preview = { count = #entry.user_data.references, value = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n") }
            vim.api.nvim_buf_delete(buf, { force = true })
          end
        end
      end
      require("obsidian.picker").find_notes { show_existing_only = false }
      search.find_async = original
      return preview
    ]]
    eq(2, preview.count)
    eq({ kind = "markdown", value = preview.value }, run_resolve(items[1]).documentation)

    child.lua [[
      local path = tostring(Obsidian.dir / "sub/Missing Note.md")
      vim.fn.writefile({ "# Now resolved" }, path)
      require("obsidian.lsp.watchfiles").handle { { type = "created", path = path } }
    ]]
    eq({}, missing_items())
    child.lua [=[
      local path = tostring(Obsidian.dir / "sub/Missing Note.md")
      vim.fn.delete(path)
      require("obsidian.lsp.watchfiles").handle { { type = "deleted", path = path } }
      local buf = vim.fn.bufadd(tostring(Obsidian.dir / "sub/links.md"))
      vim.fn.bufload(buf)
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "[[Unsaved Target]]" })
    ]=]
    items = missing_items()
    eq(1, #items)
    eq("[[Unsaved Target]]", items[1].textEdit.newText)
    child.lua [[Obsidian.opts.link.style = "markdown"]]
    items = missing_items()
    eq("[Unsaved Target](Unsaved%20Target)", items[1].textEdit.newText)
    accept_completion(items[1])
    eq({ "[Unsaved Target](Unsaved%20Target)" }, child.api.nvim_buf_get_lines(0, 0, -1, false))
  end
end

T["completion"]["keeps missing attachment destinations distinct across directories"] = function()
  h.child_mock_vault_contents(child, {
    ["a/Index.md"] = "![[media/pic.png]] ![[photo.jpg]]",
    ["b/Index.md"] = "![[media/pic.png]] ![[photo.jpg]]",
    ["c/Index.md"] = "![[pi]]",
  })
  h.child_setup_cache(child, { enabled = false })
  child.cmd("edit " .. tostring(child.Obsidian.dir / "c/Index.md"))
  child.lua [[Obsidian.opts.attachments.folder = "./"]]
  warm_references()

  local links = {}
  for _, item in ipairs(run_completion(0, 5).items) do
    if item.detail == "Unresolved attachment" then
      links[#links + 1] = item.textEdit.newText
    end
  end
  table.sort(links)
  eq({ "[[../a/media/pic.png]]", "[[../a/photo.jpg]]", "[[../b/media/pic.png]]", "[[../b/photo.jpg]]" }, links)
end

T["completion"]["qualifies duplicate attachments and updates cached links and ranges"] = function()
  h.child_mock_vault_contents(child, {
    ["notes/source.md"] = "[[pi]]",
    ["a/pic.png"] = "",
    ["b/pic.png"] = "",
    [".hidden/pic.png"] = "",
    ["ignored.png"] = "",
    [".gitignore"] = "ignored.png",
  })
  h.child_setup_cache(child)
  child.cmd("edit " .. tostring(child.Obsidian.dir / "notes/source.md"))
  child.lua [[Obsidian.opts.link.format = "shortest"]]
  local function links(pos)
    local out = {}
    for _, item in ipairs(run_completion(0, pos).items) do
      if item.detail == "Attachment" then
        eq(pos + 2, item.textEdit.range["end"].character)
        out[#out + 1] = item.textEdit.newText
      end
    end
    table.sort(out)
    return out
  end
  eq({ "[[a/pic.png]]", "[[b/pic.png]]" }, links(4))
  child.lua [[
    Obsidian.opts.link.format = "relative"
    Obsidian.opts.link.style = "markdown"
  ]]
  child.api.nvim_buf_set_lines(0, 0, -1, false, { "![[pic]]" })
  eq({ "[pic.png](../a/pic.png)", "[pic.png](../b/pic.png)" }, links(6))
end

T["completion"]["preserves delimiters in unresolved destinations"] = function()
  h.child_mock_vault_contents(child, {
    ["source.md"] = "[[na]]",
    ["links.md"] = "[name](Name%5D%5DSuffix%25AB.md)",
  })
  h.child_setup_cache(child, { enabled = false })
  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.lua [[Obsidian.opts.completion.create_new = false]]

  warm_references()
  local function unresolved_text()
    for _, item in ipairs(run_completion(0, 4).items) do
      if item.detail == "Unresolved link" then
        return item.textEdit.newText
      end
    end
  end

  eq("[[Name%5D%5DSuffix%25AB.md]]", unresolved_text())
  child.lua [[Obsidian.opts.link.style = "markdown"]]
  eq("[Name\\]\\]Suffix%AB.md](Name%5D%5DSuffix%25AB.md)", unresolved_text())
end

T["completion"]["cached note references use unsaved loaded metadata"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[[ua",
    ["target.md"] = "---\naliases:\n  - Saved Alias\n---\nTarget content",
  })

  child.lua [[require("obsidian.cache").setup { enabled = true, backend = "memory" }]]
  h.child_wait(child, [[return require("obsidian.cache").is_ready()]], { desc = "cache ready" })
  child.cmd("edit " .. tostring(child.Obsidian.dir / "target.md"))
  child.api.nvim_buf_set_lines(0, 0, 4, false, { "---", "aliases:", "  - Unsaved Alias", "---" })
  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.api.nvim_win_set_cursor(0, { 1, 4 })

  local result = run_completion(0, 4)
  assert(
    vim.iter(result.items or {}):any(function(candidate)
      return candidate.textEdit and candidate.textEdit.newText == "[[target|Unsaved Alias]]"
    end),
    "unsaved alias was missing from cached reference completion"
  )
  assert(not vim.iter(result.items or {}):any(function(candidate)
    return candidate.textEdit and candidate.textEdit.newText == "[[target|Saved Alias]]"
  end), "stale cached alias was offered for a modified buffer")
end

T["completion"]["documentation resolves lazily through completionItem/resolve"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["test.md"] = "[[ta",
    ["target.md"] = [==[
---
id: explicit-id
title: My Target Note
tags: []
---
Some content
]==],
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "test.md"))
  child.api.nvim_win_set_cursor(0, { 1, 4 })

  local result = run_completion(0, 4)
  local item = vim.iter(result.items or {}):find(function(candidate)
    return candidate.label == "[[target]]"
  end)
  assert(item, "no completion item for target")

  -- Documentation is not resolved eagerly; the item only carries the payload
  -- needed by completionItem/resolve.
  eq(nil, item.documentation)
  assert(item.data and item.data.obsidian_note_preview, "no resolve data on item")

  local resolved = run_resolve(item)
  eq("markdown", resolved.documentation.kind)
  eq(true, resolved.documentation.value:find("**title:** My Target Note", 1, true) ~= nil)
  eq(true, resolved.documentation.value:find("**id:** `explicit-id`", 1, true) ~= nil)
end

T["completion"]["documentation falls back to the first H1"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["test.md"] = "[[ta",
    ["target.md"] = [==[
---
tags: []
---

An intro paragraph before the heading.

# Central Limit Theorem

Body text
]==],
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "test.md"))
  child.api.nvim_win_set_cursor(0, { 1, 4 })

  local result = run_completion(0, 4)
  local item = vim.iter(result.items or {}):find(function(candidate)
    return candidate.label == "[[target]]"
  end)
  assert(item, "no completion item for target")
  local resolved = run_resolve(item)
  eq(true, resolved.documentation.value:find("**title:** Central Limit Theorem", 1, true) ~= nil)
  -- The id derived from the filename is shown as before.
  eq(true, resolved.documentation.value:find("**id:** `target`", 1, true) ~= nil)
end

T["completion"]["documentation omits title when note has none"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["test.md"] = "[[ta",
    ["target.md"] = [==[
---
tags: []
---
Visible intro line.
]==],
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "test.md"))
  child.api.nvim_win_set_cursor(0, { 1, 4 })

  local result = run_completion(0, 4)
  local item = vim.iter(result.items or {}):find(function(candidate)
    return candidate.label == "[[target]]"
  end)
  assert(item, "no completion item for target")
  local resolved = run_resolve(item)
  eq(nil, resolved.documentation.value:find("**title:**", 1, true))
  eq(nil, resolved.documentation.value:find("**preview:**", 1, true))
  eq(true, resolved.documentation.value:find("**path:**", 1, true) ~= nil)
end

T["completion"]["documentation truncates long titles"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["test.md"] = "[[ta",
    ["target.md"] = "# " .. string.rep("x", 100),
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "test.md"))
  child.api.nvim_win_set_cursor(0, { 1, 4 })

  local result = run_completion(0, 4)
  local item = vim.iter(result.items or {}):find(function(candidate)
    return candidate.label == "[[target]]"
  end)
  assert(item, "no completion item for target")
  local resolved = run_resolve(item)
  local title = resolved.documentation.value:match "%*%*title:%*%* ([^\n]*)"
  assert(title, "no title line in documentation")
  eq(80, vim.fn.strchars(title))
  eq(true, vim.endswith(title, "…"))
end

T["completion"]["resolves documentation through the LSP client"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[[ta",
    ["target.md"] = "# Target Heading",
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  h.child_wait_for_lsp_client(child, "obsidian-ls")
  eq(
    true,
    child.lua [[return vim.lsp.get_clients({ name = "obsidian-ls" })[1].server_capabilities.completionProvider.resolveProvider]]
  )

  local list = h.child_lsp_request(
    child,
    "obsidian-ls",
    "textDocument/completion",
    [[{
    textDocument = { uri = require("obsidian.compat").uri.from_buf(0) },
    position = { line = 0, character = 4 },
  }]],
    { desc = "completion via client" }
  )

  local item = vim.iter(list.items or {}):find(function(candidate)
    return candidate.label == "[[target]]"
  end)
  assert(item, "no completion item for target")

  local resolved = h.child_lsp_request(child, "obsidian-ls", "completionItem/resolve", vim.inspect(item), {
    desc = "resolve via client",
  })
  eq("markdown", resolved.documentation.kind)
  eq(true, resolved.documentation.value:find("**title:** Target Heading", 1, true) ~= nil)
end

T["completion"]["note_preview resolver overrides documentation"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["test.md"] = "[[ta",
    ["target.md"] = "# Target Heading",
  })

  child.lua [[
    Obsidian.opts.resolvers.note_preview = function(ctx, done)
      done("custom preview: " .. tostring(ctx.note.id) .. " (" .. ctx.scope .. ")")
    end
  ]]

  child.cmd("edit " .. tostring(child.Obsidian.dir / "test.md"))
  child.api.nvim_win_set_cursor(0, { 1, 4 })

  local result = run_completion(0, 4)
  local item = vim.iter(result.items or {}):find(function(candidate)
    return candidate.label == "[[target]]"
  end)
  assert(item, "no completion item for target")
  local resolved = run_resolve(item)
  eq("custom preview: target (lsp.completion)", resolved.documentation.value)

  child.lua [[Obsidian.opts.resolvers.note_preview = nil]]
end

T["completion"]["documentation falls back to builtin when resolver fails"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["test.md"] = "[[ta",
    ["target.md"] = "# Target Heading",
  })

  child.lua [[
    Obsidian.opts.resolvers.note_preview = function(_, done)
      done(nil, "100% broken")
    end
  ]]

  child.cmd("edit " .. tostring(child.Obsidian.dir / "test.md"))
  child.api.nvim_win_set_cursor(0, { 1, 4 })

  local result = run_completion(0, 4)
  local item = vim.iter(result.items or {}):find(function(candidate)
    return candidate.label == "[[target]]"
  end)
  assert(item, "no completion item for target")
  local resolved = run_resolve(item)
  eq(true, resolved.documentation.value:find("**title:** Target Heading", 1, true) ~= nil)

  child.lua [[Obsidian.opts.resolvers.note_preview = nil]]
end

T["completion"]["searches vault headings without cache"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[[##api",
    ["target.md"] = "# HTTP API Guide",
  })

  child.lua [[require("obsidian.cache").shutdown()]]
  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.api.nvim_win_set_cursor(0, { 1, 7 })

  local result = run_completion(0, 7)
  local item = vim.iter(result.items or {}):find(function(candidate)
    return candidate.label == "HTTP API Guide — target"
  end)
  assert(item, "no vault heading completion found")
  eq("[[target#HTTP API Guide]]", item.textEdit.newText)
  local resolved = run_resolve(item)
  eq("markdown", resolved.documentation.kind)
  eq(true, resolved.documentation.value:find("**title:** HTTP API Guide", 1, true) ~= nil)
end

T["completion"]["searches normalized heading anchors without cache"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[[##http-api",
    ["target.md"] = "# HTTP API Guide",
  })

  child.lua [[require("obsidian.cache").shutdown()]]
  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.api.nvim_win_set_cursor(0, { 1, 12 })

  local result = run_completion(0, 12)
  local item = vim.iter(result.items or {}):find(function(candidate)
    return candidate.label == "HTTP API Guide — target"
  end)
  assert(item, "no normalized heading completion found")
end

T["completion"]["heading search takes precedence over block syntax"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[[##x^2",
    ["target.md"] = "# x^2 Formula",
  })

  child.lua [[require("obsidian.cache").shutdown()]]
  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.api.nvim_win_set_cursor(0, { 1, 7 })

  local result = run_completion(0, 7)
  local item = vim.iter(result.items or {}):find(function(candidate)
    return candidate.label == "x^2 Formula — target"
  end)
  assert(item, "caret heading query was not completed")
end

T["completion"]["uses parseable anchors for headings with wiki delimiters"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[[##input",
    ["target.md"] = "# Input | Output",
  })

  child.lua [[require("obsidian.cache").shutdown()]]
  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.api.nvim_win_set_cursor(0, { 1, 9 })

  local result = run_completion(0, 9)
  local item = vim.iter(result.items or {}):find(function(candidate)
    return candidate.label == "Input | Output — target"
  end)
  assert(item, "no delimiter heading completion found")
  eq("[[target#input--output]]", item.textEdit.newText)
end

T["completion"]["disambiguates duplicate note basenames"] = function()
  child.fn.mkdir(tostring(child.Obsidian.dir / "one"), "p")
  child.fn.mkdir(tostring(child.Obsidian.dir / "two"), "p")
  h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[[##shared",
    ["one/target.md"] = "# Shared One",
    ["two/target.md"] = "# Shared Two",
  })

  child.lua [[require("obsidian.cache").shutdown()]]
  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.api.nvim_win_set_cursor(0, { 1, 10 })

  local result = run_completion(0, 10)
  local links = {}
  for _, item in ipairs(result.items or {}) do
    if item.label == "Shared One — target" or item.label == "Shared Two — target" then
      links[#links + 1] = item.textEdit.newText
      -- Documentation must stay resolvable through the disambiguation path.
      local heading = item.label:match "^(.*) — target$"
      local resolved = run_resolve(item)
      eq("markdown", resolved.documentation.kind)
      eq(true, resolved.documentation.value:find("**title:** " .. heading, 1, true) ~= nil)
    end
  end
  table.sort(links)
  eq({
    "[[one/target#Shared One|target ❯ Shared One]]",
    "[[two/target#Shared Two|target ❯ Shared Two]]",
  }, links)
end

T["completion"]["disambiguates every named-note heading without duplicating its label"] = function()
  local files = h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[[target#sh",
    ["one/target.md"] = "# Shared",
    ["two/target.md"] = "# Shared",
    ["three/target.md"] = "# Shared",
  })
  child.cmd("edit " .. files["source.md"])
  child.api.nvim_win_set_cursor(0, { 1, 11 })
  local links = {}
  for _, item in ipairs(run_completion(0, 11).items) do
    if item.label == "[[target#Shared]]" then
      links[#links + 1] = item.textEdit.newText
    end
  end
  table.sort(links)
  eq({
    "[[one/target#Shared|target ❯ Shared]]",
    "[[three/target#Shared|target ❯ Shared]]",
    "[[two/target#Shared|target ❯ Shared]]",
  }, links)
end

T["completion"]["lists vault headings with an empty query"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[[##",
    ["target.md"] = "# Any Heading",
  })

  child.lua [[require("obsidian.cache").shutdown()]]
  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.api.nvim_win_set_cursor(0, { 1, 4 })

  local result = run_completion(0, 4)
  local item = vim.iter(result.items or {}):find(function(candidate)
    return candidate.label == "Any Heading — target"
  end)
  assert(item, "no heading completion found for empty query")
end

T["completion"]["searches cached vault headings without filesystem search"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[[##cache",
    ["target.md"] = "# Cache Heading",
  })

  child.lua [[require("obsidian.cache").setup { enabled = true, backend = "memory" }]]
  h.child_wait(child, [[return require("obsidian.cache").is_ready()]], { desc = "cache ready" })
  child.lua [[
    local search = require "obsidian.search"
    _G.original_find_notes_async = search.find_notes_async
    search.find_notes_async = function()
      error "filesystem heading search should not run"
    end
  ]]

  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.api.nvim_win_set_cursor(0, { 1, 9 })
  local result = run_completion(0, 9)

  child.lua [[
    require("obsidian.search").find_notes_async = _G.original_find_notes_async
    _G.original_find_notes_async = nil
    require("obsidian.cache").shutdown()
  ]]

  local item = vim.iter(result.items or {}):find(function(candidate)
    return candidate.label == "Cache Heading — target"
  end)
  assert(item, "no cached vault heading completion found")
  eq("[[target#Cache Heading]]", item.textEdit.newText)
end

T["completion"]["cached heading search uses unsaved loaded buffers"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[[##unsaved",
    ["target.md"] = "# Old Heading",
  })

  child.lua [[require("obsidian.cache").setup { enabled = true, backend = "memory" }]]
  h.child_wait(child, [[return require("obsidian.cache").is_ready()]], { desc = "cache ready" })
  child.cmd("edit " .. tostring(child.Obsidian.dir / "target.md"))
  child.api.nvim_buf_set_lines(0, 0, 1, false, { "# Unsaved Heading" })
  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.api.nvim_win_set_cursor(0, { 1, 11 })

  local result = run_completion(0, 11)
  child.lua [[require("obsidian.cache").shutdown()]]

  local item = vim.iter(result.items or {}):find(function(candidate)
    return candidate.label == "Unsaved Heading — target"
  end)
  assert(item, "no unsaved loaded heading completion found")
  eq("[[target#Unsaved Heading]]", item.textEdit.newText)
end

T["completion"]["vault heading completion honors markdown link style"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[[##api",
    ["target.md"] = "# HTTP API Guide",
  })

  child.lua [[
    require("obsidian.cache").shutdown()
    Obsidian.opts.link.style = "markdown"
  ]]
  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.api.nvim_win_set_cursor(0, { 1, 7 })

  local result = run_completion(0, 7)
  child.lua [[Obsidian.opts.link.style = "wiki"]]
  local item = vim.iter(result.items or {}):find(function(candidate)
    return candidate.label == "HTTP API Guide — target"
  end)
  assert(item, "no markdown vault heading completion found")
  eq("[target ❯ HTTP API Guide](target.md#http-api-guide)", item.textEdit.newText)
end

T["completion"]["preserves heading case in current-note wiki-link labels"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["test.md"] = "# HTTP API Guide\n\n[[#http",
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "test.md"))
  child.api.nvim_win_set_cursor(0, { 3, 7 })

  local result = run_completion(2, 7)
  local item = vim.iter(result.items or {}):find(function(candidate)
    return candidate.textEdit and candidate.textEdit.newText == "[[#HTTP API Guide]]"
  end)

  assert(item, "no case-preserving current-note heading completion found")
  eq("[[#HTTP API Guide]]", item.label)
  -- In-buffer anchor items keep their static inline documentation and are not
  -- registered for lazy resolution.
  eq(true, item.documentation ~= nil and item.documentation.value:find("[[#HTTP API Guide]]", 1, true) ~= nil)
  eq(nil, item.data)
end

T["completion"]["preserves heading case in named-note wiki links"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["test.md"] = "[[target#http",
    ["target.md"] = "# HTTP API Guide",
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "test.md"))
  child.api.nvim_win_set_cursor(0, { 1, 14 })

  local result = run_completion(0, 14)
  local item = vim.iter(result.items or {}):find(function(candidate)
    return candidate.textEdit and candidate.textEdit.newText == "[[target#HTTP API Guide]]"
  end)

  assert(item, "no case-preserving heading completion found")
  eq("[[target#HTTP API Guide]]", item.label)
end

T["completion"]["preserves nested heading case in named-note wiki links"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["test.md"] = "[[target#parent-heading#chi",
    ["target.md"] = "# Parent Heading\n\n## Child Heading",
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "test.md"))
  child.api.nvim_win_set_cursor(0, { 1, 27 })

  local result = run_completion(0, 27)
  local item = vim.iter(result.items or {}):find(function(candidate)
    return candidate.textEdit and candidate.textEdit.newText == "[[target#Parent Heading#Child Heading]]"
  end)

  assert(item, "no case-preserving nested heading completion found")
  eq("[[target#Parent Heading#Child Heading]]", item.label)
end

T["completion"]["uses normalized wiki anchors when heading text contains link syntax"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["test.md"] = "[[target#http",
    ["target.md"] = "# HTTP | API",
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "test.md"))
  child.api.nvim_win_set_cursor(0, { 1, 13 })

  local result = run_completion(0, 13)
  local item = vim.iter(result.items or {}):find(function(candidate)
    return candidate.textEdit and candidate.textEdit.newText == "[[target#http--api]]"
  end)

  assert(item, "no syntax-safe heading completion found")
  eq("[[target#http--api]]", item.label)
end

T["completion"]["creates a vault-wide block reference from unlabeled content"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[[^^needle",
    ["target.md"] = "A needle paragraph",
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.api.nvim_win_set_cursor(0, { 1, 10 })

  local result = run_completion(0, 10)
  local item = vim.iter(result.items or {}):find(function(candidate)
    return candidate.command and candidate.command.command == "obsidian.block_reference_new"
  end)
  assert(item, "no unlabeled block completion found")
  assert(not vim.iter(result.items or {}):any(function(candidate)
    return candidate.command and candidate.command.command == "obsidian.write_note"
  end), "block search offered to create a note")

  accept_completion(item)

  local target_line = vim.iter(vim.fn.readfile(tostring(child.Obsidian.dir / "target.md"))):find(function(line)
    return vim.startswith(line, "A needle paragraph")
  end)
  assert(target_line, "target paragraph disappeared")
  local block_id = target_line:match "(%^[0-9a-f]+)$"
  assert(block_id, "target paragraph has no generated block ID")
  eq("A needle paragraph " .. block_id, target_line)
  eq("[[target#" .. block_id .. "]]", child.api.nvim_get_current_line())
end

T["completion"]["honors min chars for vault block queries while warming the index"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[[^^n",
    ["target.md"] = "A needle paragraph",
  })
  child.lua [[Obsidian.opts.completion.min_chars = 2]]

  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.api.nvim_win_set_cursor(0, { 1, 5 })
  local result = run_completion(0, 5)
  eq({}, result.items)

  child.api.nvim_buf_set_lines(0, 0, 1, false, { "[[^^ne" })
  child.api.nvim_win_set_cursor(0, { 1, 6 })
  result = run_completion(0, 6)
  assert(
    vim.iter(result.items or {}):any(function(candidate)
      return candidate.label == "A needle paragraph — target"
    end),
    "vault block completion did not use the warmed index at min_chars"
  )
end

T["completion"]["coalesces overlapping vault block queries to the latest request"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[[^^old",
    ["target.md"] = "Old block\n\nNew block",
  })
  child.lua [=[
    _G.block_items_materialized = 0
    Obsidian.opts.link.style = function(opts)
      _G.block_items_materialized = _G.block_items_materialized + 1
      return "[[" .. opts.path .. (opts.block and "#" .. opts.block.id or "") .. "]]"
    end
  ]=]

  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.api.nvim_win_set_cursor(0, { 1, 7 })
  local responses = h.child_await(
    child,
    [=[
      local handler = require "obsidian.lsp.handlers.completion"
      local responses = {}
      local callbacks = 0
      local function params()
        return {
          textDocument = { uri = require("obsidian.compat").uri.from_buf(0) },
          position = { line = 0, character = 7 },
        }
      end
      local function finish(name, response)
        responses[name] = response
        callbacks = callbacks + 1
        if callbacks == 2 then
          responses.materialized = _G.block_items_materialized
          done(responses)
        end
      end

      handler(params(), function(_, response)
        finish("old", response)
      end)
      vim.api.nvim_buf_set_lines(0, 0, 1, false, { "[[^^new" })
      handler(params(), function(_, response)
        finish("new", response)
      end)
    ]=],
    { desc = "overlapping completion responses" }
  )

  eq({}, responses.old.items)
  eq(1, responses.materialized)
  assert(
    vim.iter(responses.new.items or {}):any(function(candidate)
      return candidate.label == "New block — target"
    end),
    "latest vault block query was not completed"
  )
end

T["completion"]["keeps generated vault block IDs unique across filtered queries"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[[^^alpha",
    ["target.md"] = "Alpha paragraph\n\nBeta paragraph",
  })
  child.lua [[
    _G.obsidian_test_sha256 = vim.fn.sha256
    vim.fn.sha256 = function(value)
      return string.rep(vim.endswith(value, ":1") and "b" or "a", 64)
    end
  ]]

  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.api.nvim_win_set_cursor(0, { 1, 9 })
  local result = run_completion(0, 9)
  local alpha = vim.iter(result.items or {}):find(function(candidate)
    return candidate.label == "Alpha paragraph — target"
  end)
  assert(alpha and alpha.command, "alpha block completion was not generated")

  child.api.nvim_buf_set_lines(0, 0, 1, false, { "[[^^beta" })
  child.api.nvim_win_set_cursor(0, { 1, 8 })
  result = run_completion(0, 8)
  child.lua [[
    vim.fn.sha256 = _G.obsidian_test_sha256
    _G.obsidian_test_sha256 = nil
  ]]
  local beta = vim.iter(result.items or {}):find(function(candidate)
    return candidate.label == "Beta paragraph — target"
  end)
  assert(beta and beta.command, "beta block completion was not generated")
  assert(
    alpha.command.arguments[1].block_id ~= beta.command.arguments[1].block_id,
    "filtered vault queries reused a generated block ID"
  )
end

T["completion"]["keeps an unsaved source overlay after its watched-file event"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "A needle paragraph\n\n[[^^",
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.api.nvim_win_set_cursor(0, { 3, 4 })
  run_completion(2, 4)

  child.api.nvim_buf_set_lines(0, 0, 1, false, { "A fresh paragraph" })
  child.api.nvim_buf_set_lines(0, 2, 3, false, { "[[^^fresh" })
  child.api.nvim_win_set_cursor(0, { 3, 9 })
  child.api.nvim_exec_autocmds("InsertLeave", {})
  local result = run_completion(2, 9)
  assert(
    vim.iter(result.items or {}):any(function(candidate)
      return candidate.label == "A fresh paragraph — source"
    end),
    "cached block index did not include unsaved buffer changes"
  )

  child.lua [[
    require("obsidian.lsp.handlers.did_change_watched_files") {
      changes = {
        {
          uri = require("obsidian.compat").uri.from_fname(vim.api.nvim_buf_get_name(0)),
          type = vim.lsp.protocol.FileChangeType.Changed,
        },
      },
    }
  ]]
  result = run_completion(2, 9)

  local item = vim.iter(result.items or {}):find(function(candidate)
    return candidate.command and candidate.label == "A fresh paragraph — source"
  end)
  assert(item, "rebuilt block index did not include the source note")
  accept_completion(item)
  local lines = child.api.nvim_buf_get_lines(0, 0, -1, false)
  local block_id = lines[1]:match "(%^[0-9a-f]+)$"
  assert(block_id, "same-note block did not receive an ID")
  eq("[[source#" .. block_id .. "]]", lines[3])
end

T["completion"]["refreshes only the changed note in the vault block index"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[[^^cached",
    ["changed.md"] = "Changed cached block",
    ["untouched.md"] = "Untouched cached block",
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.api.nvim_win_set_cursor(0, { 1, 10 })
  local result = run_completion(0, 10)
  assert(
    vim.iter(result.items or {}):any(function(candidate)
      return candidate.label == "Untouched cached block — untouched"
    end),
    "initial untouched candidate was missing"
  )

  child.lua [[
    local changed = tostring(Obsidian.dir / "changed.md")
    vim.fn.writefile({ "Fresh changed block" }, changed)
    vim.fn.writefile({ "Unannounced disk block" }, tostring(Obsidian.dir / "untouched.md"))
    require("obsidian.lsp.handlers.did_change_watched_files") {
      changes = { { uri = require("obsidian.compat").uri.from_fname(changed), type = vim.lsp.protocol.FileChangeType.Changed } },
    }
  ]]

  child.api.nvim_buf_set_lines(0, 0, 1, false, { "[[^^fresh" })
  child.api.nvim_win_set_cursor(0, { 1, 9 })
  result = run_completion(0, 9)
  assert(
    vim.iter(result.items or {}):any(function(candidate)
      return candidate.label == "Fresh changed block — changed"
    end),
    "changed note candidate was not refreshed"
  )

  child.api.nvim_buf_set_lines(0, 0, 1, false, { "[[^^untouched" })
  child.api.nvim_win_set_cursor(0, { 1, 13 })
  result = run_completion(0, 13)
  assert(
    vim.iter(result.items or {}):any(function(candidate)
      return candidate.label == "Untouched cached block — untouched"
    end),
    "unrelated cached note was refreshed without a watched-file event"
  )
  assert(not vim.iter(result.items or {}):any(function(candidate)
    return candidate.label == "Unannounced disk block — untouched"
  end), "unrelated disk change leaked into the incrementally refreshed index")
end

T["completion"]["uses the indexed workspace ignore filters during incremental refresh"] = function()
  child.fn.mkdir(tostring(child.Obsidian.dir / "ignored"), "p")
  h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[[^^visible",
    ["visible.md"] = "Visible target block",
    ["ignored/hidden.md"] = "Hidden ignored block",
  })
  child.lua [[
    local Path = require "obsidian.path"
    local Workspace = require "obsidian.workspace"
    local primary = assert(Workspace.new {
      name = "primary",
      path = Obsidian.dir,
      strict = true,
      overrides = { file = { ignore_filters = { "ignored/**" } } },
    })
    local secondary_dir = Path.temp { suffix = "-secondary-workspace" }
    secondary_dir:mkdir()
    local secondary_config_dir = secondary_dir / ".obsidian"
    secondary_config_dir:mkdir()
    local secondary = assert(Workspace.new {
      name = "secondary",
      path = secondary_dir,
      strict = true,
    })
    local configured = Workspace.list()
    configured[1] = primary
    configured[#configured + 1] = secondary
    Workspace.set(primary)
    _G.primary_block_workspace = primary
    _G.secondary_block_workspace = secondary
    _G.secondary_block_workspace_dir = secondary_dir
  ]]

  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.api.nvim_win_set_cursor(0, { 1, 11 })
  local result = run_completion(0, 11)
  assert(
    vim.iter(result.items or {}):any(function(candidate)
      return candidate.label == "Visible target block — visible"
    end),
    "primary workspace index did not finish building"
  )

  child.lua [[
    local Workspace = require "obsidian.workspace"
    Workspace.set(_G.secondary_block_workspace)
    local hidden = tostring(_G.primary_block_workspace.root / "ignored" / "hidden.md")
    vim.fn.writefile({ "Hidden refreshed block" }, hidden)
    require("obsidian.lsp.handlers.did_change_watched_files") {
      changes = { { uri = require("obsidian.compat").uri.from_fname(hidden), type = vim.lsp.protocol.FileChangeType.Changed } },
    }
    Workspace.set(_G.primary_block_workspace)
  ]]

  child.api.nvim_buf_set_lines(0, 0, 1, false, { "[[^^hidden" })
  child.api.nvim_win_set_cursor(0, { 1, 10 })
  result = run_completion(0, 10)
  child.lua [[
    vim.fn.delete(tostring(_G.secondary_block_workspace_dir), "rf")
    _G.primary_block_workspace = nil
    _G.secondary_block_workspace = nil
    _G.secondary_block_workspace_dir = nil
  ]]
  assert(not vim.iter(result.items or {}):any(function(candidate)
    return candidate.label == "Hidden refreshed block — hidden"
  end), "incremental refresh ignored the indexed workspace's file.ignore_filters")
end

T["completion"]["retains a saved buffer overlay until the vault index is invalidated"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[[^^old",
    ["target.md"] = "Old target block",
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.api.nvim_win_set_cursor(0, { 1, 7 })
  local result = run_completion(0, 7)
  assert(
    vim.iter(result.items or {}):any(function(candidate)
      return candidate.label == "Old target block — target"
    end),
    "initial disk-backed block candidate was missing"
  )

  child.cmd("edit " .. tostring(child.Obsidian.dir / "target.md"))
  local target_bufnr = child.api.nvim_get_current_buf()
  child.api.nvim_buf_set_lines(target_bufnr, 0, -1, false, { "Fresh target block" })
  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.api.nvim_buf_set_lines(0, 0, 1, false, { "[[^^fresh" })
  child.api.nvim_win_set_cursor(0, { 1, 9 })
  result = run_completion(0, 9)
  assert(
    vim.iter(result.items or {}):any(function(candidate)
      return candidate.label == "Fresh target block — target"
    end),
    "modified-buffer overlay was missing"
  )

  child.lua(("vim.bo[%d].modified = false"):format(target_bufnr))
  result = run_completion(0, 9)
  assert(
    vim.iter(result.items or {}):any(function(candidate)
      return candidate.label == "Fresh target block — target"
    end),
    "saved-buffer overlay was dropped before index invalidation"
  )

  child.lua [[
    local target = tostring(Obsidian.dir / "target.md")
    vim.fn.writefile({ "External target block" }, target)
    require("obsidian.lsp.handlers.did_change_watched_files") {
      changes = { { uri = require("obsidian.compat").uri.from_fname(target), type = vim.lsp.protocol.FileChangeType.Changed } },
    }
  ]]
  child.api.nvim_buf_set_lines(0, 0, 1, false, { "[[^^external" })
  child.api.nvim_win_set_cursor(0, { 1, 12 })
  result = run_completion(0, 12)
  assert(
    vim.iter(result.items or {}):any(function(candidate)
      return candidate.label == "External target block — target"
    end),
    "watched-file change did not replace the retained buffer overlay"
  )
end

T["completion"]["restarts a bare vault block warm-up invalidated while loading"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[[^^",
    ["target.md"] = "Stale target block",
  })
  child.lua [[
    Obsidian.opts.completion.min_chars = 2
    _G.block_search_scans = 0
    local search = require "obsidian.search"
    local find_notes_async = search.find_notes_async
    search.find_notes_async = function(term, callback, ...)
      _G.block_search_scans = _G.block_search_scans + 1
      local scan = _G.block_search_scans
      return find_notes_async(term, function(results)
        if scan == 1 then
          local target = tostring(Obsidian.dir / "target.md")
          vim.fn.writefile({ "Fresh target block" }, target)
          require("obsidian.lsp.handlers.did_change_watched_files") {
            changes = {
              { uri = require("obsidian.compat").uri.from_fname(target), type = vim.lsp.protocol.FileChangeType.Changed },
            },
          }
        end
        callback(results)
      end, ...)
    end
  ]]

  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.api.nvim_win_set_cursor(0, { 1, 4 })
  local result = run_completion(0, 4)
  eq({}, result.items)
  h.child_wait(child, [[return _G.block_search_scans == 2]], { desc = "restarted bare block-index warm-up" })

  child.api.nvim_buf_set_lines(0, 0, 1, false, { "[[^^fresh" })
  child.api.nvim_win_set_cursor(0, { 1, 9 })
  result = run_completion(0, 9)
  assert(
    vim.iter(result.items or {}):any(function(candidate)
      return candidate.label == "Fresh target block — target"
    end),
    "restarted bare warm-up did not index the watched-file change"
  )
end

T["completion"]["rebuilds a vault block index invalidated while loading"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[[^^fresh",
    ["target.md"] = "Stale target",
  })
  child.lua [[
    local target_path = tostring(Obsidian.dir / "target.md")
    vim.fn.bufload(vim.fn.bufadd(target_path))

    _G.block_search_scans = 0
    local search = require "obsidian.search"
    local find_notes_async = search.find_notes_async
    search.find_notes_async = function(term, callback, ...)
      _G.block_search_scans = _G.block_search_scans + 1
      if _G.block_search_scans == 1 then
        return find_notes_async(term, function(results)
          vim.fn.writefile({ "Fresh external target" }, target_path)
          require("obsidian.lsp.handlers.did_change_watched_files") {
            changes = {
              { uri = require("obsidian.compat").uri.from_fname(target_path), type = vim.lsp.protocol.FileChangeType.Changed },
            },
          }
          callback(results)
        end, ...)
      end
      return find_notes_async(term, callback, ...)
    end
  ]]

  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.api.nvim_win_set_cursor(0, { 1, 9 })
  local result = run_completion(0, 9)

  eq(2, child.lua_get "_G.block_search_scans")
  assert(
    vim.iter(result.items or {}):any(function(candidate)
      return candidate.label == "Fresh external target — target"
    end),
    "completion used an invalidated block index"
  )
end

T["completion"]["keeps a newer vault block index build when a stale build finishes"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[[^^old",
    ["target.md"] = "New target block",
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.api.nvim_win_set_cursor(0, { 1, 7 })
  local result = h.child_await(
    child,
    [=[
      local completion_handler = require "obsidian.lsp.handlers.completion"
      local watch_handler = require "obsidian.lsp.handlers.did_change_watched_files"
      local search = require "obsidian.search"
      local find_notes_async = search.find_notes_async
      local scan_callbacks = {}
      local scans = 0
      local latest_response
      local function params()
        return {
          textDocument = { uri = require("obsidian.compat").uri.from_buf(0) },
          position = { line = 0, character = 7 },
        }
      end

      search.find_notes_async = function(term, callback, ...)
        scans = scans + 1
        local scan = scans
        scan_callbacks[scan] = callback
        if scan == 1 then
          return find_notes_async(term, function(results)
            watch_handler {
              changes = {
                {
                  uri = require("obsidian.compat").uri.from_fname(tostring(Obsidian.dir / "target.md")),
                  type = vim.lsp.protocol.FileChangeType.Changed,
                },
              },
            }
            vim.api.nvim_buf_set_lines(0, 0, 1, false, { "[[^^new" })
            completion_handler(params(), function(_, response)
              latest_response = response
            end)

            scan_callbacks[1](results)
            scan_callbacks[2](results)
            vim.schedule(function()
              done { scans = scans, latest_response = latest_response }
            end)
          end, ...)
        end
      end

      completion_handler(params(), function() end)
    ]=],
    { desc = "stale and current vault block index builds" }
  )

  eq(2, result.scans)
  assert(result.latest_response, "newer vault block index build did not settle its request")
  assert(
    vim.iter(result.latest_response.items or {}):any(function(candidate)
      return candidate.label == "New target block — target"
    end),
    "newer vault block index build did not return its completion"
  )
end

T["completion"]["refreshes vault block candidates after note creation and deletion"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[[^^alpha",
    ["old.md"] = "Alpha original",
    ["untouched.md"] = "Untouched cached block",
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.api.nvim_win_set_cursor(0, { 1, 9 })
  local result = run_completion(0, 9)
  assert(
    vim.iter(result.items or {}):any(function(candidate)
      return candidate.label == "Alpha original — old"
    end),
    "initial vault block candidate was missing"
  )

  child.lua [[
    local created = tostring(Obsidian.dir / "new.md")
    vim.fn.writefile({ "Beta created" }, created)
    vim.fn.writefile({ "Unannounced disk block" }, tostring(Obsidian.dir / "untouched.md"))
    require("obsidian.lsp.handlers.did_change_watched_files") {
      changes = { { uri = require("obsidian.compat").uri.from_fname(created), type = vim.lsp.protocol.FileChangeType.Created } },
    }
  ]]
  child.api.nvim_buf_set_lines(0, 0, 1, false, { "[[^^beta" })
  child.api.nvim_win_set_cursor(0, { 1, 8 })
  result = run_completion(0, 8)
  assert(
    vim.iter(result.items or {}):any(function(candidate)
      return candidate.label == "Beta created — new"
    end),
    "created note was not added to the vault block index"
  )

  child.api.nvim_buf_set_lines(0, 0, 1, false, { "[[^^untouched" })
  child.api.nvim_win_set_cursor(0, { 1, 13 })
  result = run_completion(0, 13)
  assert(
    vim.iter(result.items or {}):any(function(candidate)
      return candidate.label == "Untouched cached block — untouched"
    end),
    "note creation refreshed an unrelated cached note"
  )

  child.lua [[
    local deleted = tostring(Obsidian.dir / "old.md")
    vim.fn.delete(deleted)
    require("obsidian.lsp.handlers.did_change_watched_files") {
      changes = { { uri = require("obsidian.compat").uri.from_fname(deleted), type = vim.lsp.protocol.FileChangeType.Deleted } },
    }
  ]]
  child.api.nvim_buf_set_lines(0, 0, 1, false, { "[[^^alpha" })
  child.api.nvim_win_set_cursor(0, { 1, 9 })
  result = run_completion(0, 9)
  assert(not vim.iter(result.items or {}):any(function(candidate)
    return candidate.label == "Alpha original — old"
  end), "deleted note remained in the vault block index")

  child.api.nvim_buf_set_lines(0, 0, 1, false, { "[[^^untouched" })
  child.api.nvim_win_set_cursor(0, { 1, 13 })
  result = run_completion(0, 13)
  assert(
    vim.iter(result.items or {}):any(function(candidate)
      return candidate.label == "Untouched cached block — untouched"
    end),
    "note deletion refreshed an unrelated cached note"
  )
end

T["completion"]["creates a block embed while preserving the leading bang"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "![[^^embed needle",
    ["target.md"] = "An embed needle paragraph",
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.api.nvim_win_set_cursor(0, { 1, 17 })

  local result = run_completion(0, 17)
  local item = vim.iter(result.items or {}):find(function(candidate)
    return candidate.command and candidate.label == "An embed needle paragraph — target"
  end)
  assert(item, "no generated block embed completion found")
  accept_completion(item)

  local target_line = vim.iter(vim.fn.readfile(tostring(child.Obsidian.dir / "target.md"))):find(function(line)
    return vim.startswith(line, "An embed needle paragraph")
  end)
  assert(target_line, "embedded target paragraph disappeared")
  local block_id = target_line:match "(%^[0-9a-f]+)$"
  assert(block_id, "embedded target has no generated block ID")
  eq("![[target#" .. block_id .. "]]", child.api.nvim_get_current_line())
end

T["completion"]["honors min chars for named-note block queries"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[[target#^n",
    ["target.md"] = "A named needle paragraph",
  })
  child.lua [[Obsidian.opts.completion.min_chars = 2]]

  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.api.nvim_win_set_cursor(0, { 1, 11 })
  local result = run_completion(0, 11)
  eq({}, result.items)

  child.api.nvim_buf_set_lines(0, 0, 1, false, { "[[target#^ne" })
  child.api.nvim_win_set_cursor(0, { 1, 12 })
  result = run_completion(0, 12)
  assert(
    vim.iter(result.items or {}):any(function(candidate)
      return candidate.label == "A named needle paragraph"
    end),
    "named-note block completion did not honor min_chars"
  )
end

T["completion"]["creates a named-note block reference from unlabeled content after hash caret"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[[target#^needle",
    ["target.md"] = "A named needle paragraph",
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.api.nvim_win_set_cursor(0, { 1, 16 })

  local result = run_completion(0, 16)
  local item = vim.iter(result.items or {}):find(function(candidate)
    return candidate.command and candidate.label == "A named needle paragraph"
  end)
  assert(item, "no named-note unlabeled block completion found")
  assert(
    vim.iter(vim.lsp.completion._lsp_to_complete_items(result, "[[target#^needle")):any(function(candidate)
      return candidate.abbr == item.label
    end),
    "Neovim filtered out the named-note block completion"
  )
  accept_completion(item)

  local target_line = vim.iter(vim.fn.readfile(tostring(child.Obsidian.dir / "target.md"))):find(function(line)
    return vim.startswith(line, "A named needle paragraph")
  end)
  assert(target_line, "named-note target paragraph disappeared")
  local block_id = target_line:match "(%^[0-9a-f]+)$"
  assert(block_id, "named-note target has no generated block ID")
  eq("A named needle paragraph " .. block_id, target_line)
  eq("[[target#" .. block_id .. "]]", child.api.nvim_get_current_line())
end

T["completion"]["creates a named-note block reference from unlabeled content after bare caret"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[[target^named needle",
    ["target.md"] = "A second named needle paragraph",
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.api.nvim_win_set_cursor(0, { 1, 21 })

  local result = run_completion(0, 21)
  local item = vim.iter(result.items or {}):find(function(candidate)
    return candidate.command and candidate.label == "A second named needle paragraph"
  end)
  assert(item, "no bare-caret named-note block completion found")
  assert(
    vim.iter(vim.lsp.completion._lsp_to_complete_items(result, "[[target^named needle")):any(function(candidate)
      return candidate.abbr == item.label
    end),
    "Neovim filtered out the bare-caret named-note block completion"
  )
  accept_completion(item)

  local target_line = vim.iter(vim.fn.readfile(tostring(child.Obsidian.dir / "target.md"))):find(function(line)
    return vim.startswith(line, "A second named needle paragraph")
  end)
  assert(target_line, "bare-caret named-note target paragraph disappeared")
  local block_id = target_line:match "(%^[0-9a-f]+)$"
  assert(block_id, "bare-caret named-note target has no generated block ID")
  eq("[[target#" .. block_id .. "]]", child.api.nvim_get_current_line())
end

T["completion"]["searches and displays existing block IDs"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[[^^quote-of-the-day",
    ["target.md"] = "# Target Title\n\nUnrelated content ^quote-of-the-day",
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.api.nvim_win_set_cursor(0, { 1, 20 })

  local result = run_completion(0, 20)
  local item = vim.iter(result.items or {}):find(function(candidate)
    return candidate.label == "Unrelated content ^quote-of-the-day — target"
  end)
  assert(item, "existing block ID was not searchable and visible")
  eq(nil, item.command)
  eq("[[target#^quote-of-the-day]]", item.textEdit.newText)
  local resolved = run_resolve(item)
  eq("markdown", resolved.documentation.kind)
  eq(true, resolved.documentation.value:find("**title:** Target Title", 1, true) ~= nil)
end

T["completion"]["honors min chars for current-note block queries"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "A local paragraph\n\n[[^l",
  })
  child.lua [[Obsidian.opts.completion.min_chars = 2]]

  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.api.nvim_win_set_cursor(0, { 3, 4 })
  local result = run_completion(2, 4)
  eq({}, result.items)

  child.api.nvim_buf_set_lines(0, 2, 3, false, { "[[^lo" })
  child.api.nvim_win_set_cursor(0, { 3, 5 })
  result = run_completion(2, 5)
  assert(
    vim.iter(result.items or {}):any(function(candidate)
      return candidate.label == "A local paragraph"
    end),
    "current-note block completion did not honor min_chars"
  )
end

T["completion"]["creates a current-note block reference from a bare caret trigger"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "A local paragraph\n\n[[^",
  })
  child.lua [[Obsidian.opts.completion.min_chars = 0]]

  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.api.nvim_win_set_cursor(0, { 3, 3 })

  local result = run_completion(2, 3)
  local item = vim.iter(result.items or {}):find(function(candidate)
    return candidate.command and candidate.command.command == "obsidian.block_reference_new"
  end)
  assert(item, "no current-note block completion found")
  accept_completion(item)

  local lines = child.api.nvim_buf_get_lines(0, 0, -1, false)
  local block_id = lines[1]:match "(%^[0-9a-f]+)$"
  assert(block_id, "local paragraph has no generated block ID")
  eq("A local paragraph " .. block_id, lines[1])
  eq("[[#" .. block_id .. "]]", lines[3])
end

T["completion"]["adds a block ID to the selected list item"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[[^^first item",
    ["target.md"] = "- first item\n- second item",
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.api.nvim_win_set_cursor(0, { 1, 14 })

  local result = run_completion(0, 14)
  local item = vim.iter(result.items or {}):find(function(candidate)
    return candidate.command and candidate.label == "- first item — target"
  end)
  assert(item, "no first-list-item completion found")
  accept_completion(item)

  local lines = vim.fn.readfile(tostring(child.Obsidian.dir / "target.md"))
  local first_item = vim.iter(lines):find(function(line)
    return vim.startswith(line, "- first item")
  end)
  assert(first_item and first_item:match " %^[0-9a-f]+$", "selected list item has no block ID")
  eq("- second item", lines[#lines])
end

T["completion"]["adds a multiline list-item ID on an indented line"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[[^^Paperclip",
    ["target.md"] = "- Gemmy\n    $$Paperclip / Pen$$\n- Unhelpful assistant",
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.api.nvim_win_set_cursor(0, { 1, 13 })

  local result = run_completion(0, 13)
  local item = vim.iter(result.items or {}):find(function(candidate)
    return candidate.command and candidate.label == "- Gemmy $$Paperclip / Pen$$ — target"
  end)
  assert(item, "no multiline list-item completion found")
  eq("- Gemmy $$Paperclip / Pen$$ — target", item.label)
  accept_completion(item)

  local lines = vim.fn.readfile(tostring(child.Obsidian.dir / "target.md"))
  local content_line = vim.iter(lines):enumerate():find(function(_, line)
    return line == "    $$Paperclip / Pen$$"
  end)
  assert(content_line, "list-item continuation disappeared")
  local block_id = lines[content_line + 1]:match "^    (%^[0-9a-f]+)$"
  assert(block_id, "multiline list-item ID is not on an indented line")
  eq("- Unhelpful assistant", lines[content_line + 2])
  eq("[[target#" .. block_id .. "]]", child.api.nvim_get_current_line())
end

T["completion"]["creates a reference to a whole list"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[[^^Alpha whole",
    ["target.md"] = "- Alpha whole\n- Beta whole",
  })

  child.cmd "set hidden"
  child.cmd("edit " .. tostring(child.Obsidian.dir / "target.md"))
  local target_bufnr = child.api.nvim_get_current_buf()
  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.api.nvim_win_set_cursor(0, { 1, 15 })

  local result = run_completion(0, 15)
  local item = vim.iter(result.items or {}):find(function(candidate)
    return candidate.command and candidate.label == "- Alpha whole - Beta whole — target"
  end)
  assert(item, "no whole-list completion found")
  accept_completion(item)

  local lines = child.api.nvim_buf_get_lines(target_bufnr, 0, -1, false)
  local block_id = lines[4] and lines[4]:match "^%^[0-9a-f]+$"
  assert(block_id, "whole-list ID is not surrounded by blank lines")
  eq({ "- Alpha whole", "- Beta whole", "", block_id, "" }, lines)
  eq("[[target#" .. block_id .. "]]", child.api.nvim_get_current_line())
end

T["completion"]["reuses a whole-list block ID"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[[^^Alpha manual",
    ["target.md"] = "- Alpha manual\n- Beta manual\n\n^whole-list",
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.api.nvim_win_set_cursor(0, { 1, 16 })

  local result = run_completion(0, 16)
  local item = vim.iter(result.items or {}):find(function(candidate)
    return candidate.label == "- Alpha manual - Beta manual ^whole-list — target"
  end)
  assert(item, "no existing whole-list completion found")
  eq(nil, item.command)
  eq("[[target#^whole-list]]", item.textEdit.newText)
end

T["completion"]["keeps the cursor on a same-note link after multiline list-item ID insertion"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "- Gemmy\n    $$Paperclip / Pen$$\n\n[[^Paperclip",
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.api.nvim_win_set_cursor(0, { 4, 12 })

  local result = run_completion(3, 12)
  local item = vim.iter(result.items or {}):find(function(candidate)
    return candidate.command and candidate.label:find("Paperclip", 1, true)
  end)
  assert(item, "no current-note multiline list-item completion found")
  accept_completion(item)

  local lines = child.api.nvim_buf_get_lines(0, 0, -1, false)
  local block_id = lines[3]:match "^    (%^[0-9a-f]+)$"
  assert(block_id, "same-note list item has no indented block ID")
  eq("[[#" .. block_id .. "]]", lines[5])
  eq({ 5, #lines[5] - 1 }, child.api.nvim_win_get_cursor(0))
end

T["completion"]["separates quotations from preceding list items"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[[^^quoted target",
    ["target.md"] = "- list item\n> quoted target\n> continuation",
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.api.nvim_win_set_cursor(0, { 1, 17 })

  local result = run_completion(0, 17)
  local item = vim.iter(result.items or {}):find(function(candidate)
    return candidate.command and candidate.label:find("quoted target", 1, true)
  end)
  assert(item, "no quotation completion found after list")
  eq("> quoted target > continuation — target", item.label)
end

T["completion"]["keeps lazy continuation lines inside quotations"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[[^^lazy continuation",
    ["target.md"] = "> quoted start\nlazy continuation",
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.api.nvim_win_set_cursor(0, { 1, 21 })

  local result = run_completion(0, 21)
  local item = vim.iter(result.items or {}):find(function(candidate)
    return candidate.label:find("lazy continuation", 1, true)
  end)
  assert(item, "no lazy quotation completion found")
  eq("> quoted start lazy continuation — target", item.label)
end

T["completion"]["reuses an existing block ID"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[[^^manual needle",
    ["target.md"] = "A manual needle ^manual",
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.api.nvim_win_set_cursor(0, { 1, 17 })

  local result = run_completion(0, 17)
  local item = vim.iter(result.items or {}):find(function(candidate)
    return candidate.label == "A manual needle ^manual — target"
  end)
  assert(item, "no existing block completion found")
  eq(nil, item.command)
  eq("[[target#^manual]]", item.textEdit.newText)
  accept_completion(item)

  eq("[[target#^manual]]", child.api.nvim_get_current_line())
  eq("A manual needle ^manual", vim.fn.readfile(tostring(child.Obsidian.dir / "target.md"))[1])
end

T["completion"]["places a blockquote ID on its own line"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[[^^quoted",
    ["target.md"] = "> quoted first\n> quoted second",
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.api.nvim_win_set_cursor(0, { 1, 10 })

  local result = run_completion(0, 10)
  local item = vim.iter(result.items or {}):find(function(candidate)
    return candidate.command and candidate.label:find("quoted first", 1, true)
  end)
  assert(item, "no blockquote completion found")
  eq("> quoted first > quoted second — target", item.label)
  accept_completion(item)

  local lines = vim.fn.readfile(tostring(child.Obsidian.dir / "target.md"))
  local second = vim.iter(lines):enumerate():find(function(_, line)
    return line == "> quoted second"
  end)
  assert(second, "quoted block disappeared")
  eq("", lines[second + 1])
  assert(lines[second + 2]:match "^%^[0-9a-f]+$", "blockquote ID is not standalone")
end

T["completion"]["separates callouts from paragraphs and surrounds their IDs with blank lines"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[[^^Callout body",
    ["target.md"] = "A plain paragraph\n> [!note] Quoted target\n> Callout body\n\nA trailing paragraph",
  })

  child.cmd "set hidden"
  child.cmd("edit " .. tostring(child.Obsidian.dir / "target.md"))
  local target_bufnr = child.api.nvim_get_current_buf()
  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.api.nvim_win_set_cursor(0, { 1, 16 })

  local result = run_completion(0, 16)
  local expected_label = "> [!note] Quoted target > Callout body — target"
  local item = vim.iter(result.items or {}):find(function(candidate)
    return candidate.command and candidate.label == expected_label
  end)
  assert(item, "no callout completion found")
  eq(expected_label, item.label)
  accept_completion(item)

  local lines = child.api.nvim_buf_get_lines(target_bufnr, 0, -1, false)
  local block_id = lines[5] and lines[5]:match "^%^[0-9a-f]+$"
  assert(block_id, "callout ID is not surrounded by blank lines")
  eq(
    { "A plain paragraph", "> [!note] Quoted target", "> Callout body", "", block_id, "", "A trailing paragraph" },
    lines
  )
  eq("[[target#" .. block_id .. "]]", child.api.nvim_get_current_line())
end

T["completion"]["places a table ID on its own line"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[[^^value",
    ["target.md"] = "Key | Value\n--- | ---\nOne | Two",
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.api.nvim_win_set_cursor(0, { 1, 9 })

  local result = run_completion(0, 9)
  local item = vim.iter(result.items or {}):find(function(candidate)
    return candidate.command and candidate.label:find("Key | Value", 1, true)
  end)
  assert(item, "no table completion found")
  eq("Key | Value --- | --- One | Two — target", item.label)
  accept_completion(item)

  local lines = vim.fn.readfile(tostring(child.Obsidian.dir / "target.md"))
  local last_row = vim.iter(lines):enumerate():find(function(_, line)
    return line == "One | Two"
  end)
  assert(last_row, "table disappeared")
  eq("", lines[last_row + 1])
  assert(lines[last_row + 2]:match "^%^[0-9a-f]+$", "table ID is not standalone")
end

T["completion"]["separates tables from adjacent paragraphs"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[[^^plain target",
    ["target.md"] = "Key | Value\n--- | ---\nOne | Two\nA plain target",
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.api.nvim_win_set_cursor(0, { 1, 16 })

  local result = run_completion(0, 16)
  local item = vim.iter(result.items or {}):find(function(candidate)
    return candidate.command and candidate.label:find("plain target", 1, true)
  end)
  assert(item, "no paragraph completion found after table")
  eq("A plain target — target", item.label)
  accept_completion(item)

  local lines = vim.fn.readfile(tostring(child.Obsidian.dir / "target.md"))
  local target_line = vim.iter(lines):find(function(line)
    return vim.startswith(line, "A plain target")
  end)
  assert(target_line, "paragraph after table disappeared")
  local block_id = target_line:match "(%^[0-9a-f]+)$"
  assert(block_id, "paragraph after table did not receive an inline ID")
  eq("A plain target " .. block_id, target_line)
  eq("[[target#" .. block_id .. "]]", child.api.nvim_get_current_line())
end

T["completion"]["keeps list-like rows inside tables"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[[^^foo",
    ["target.md"] = "Name | Value\n--- | ---\n- foo | bar",
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.api.nvim_win_set_cursor(0, { 1, 7 })

  local result = run_completion(0, 7)
  assert(
    vim.iter(result.items or {}):any(function(candidate)
      return candidate.label == "Name | Value --- | --- - foo | bar — target"
    end),
    "no complete table candidate found"
  )
  assert(not vim.iter(result.items or {}):any(function(candidate)
    return candidate.label == "- foo | bar — target"
  end), "table row was exposed as a list-item candidate")
end

T["completion"]["updates a loaded unsaved target without overwriting it"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[[^^needle",
    ["target.md"] = "Old on-disk paragraph",
  })

  child.cmd "set hidden"
  child.cmd("edit " .. tostring(child.Obsidian.dir / "target.md"))
  local target_bufnr = child.api.nvim_get_current_buf()
  child.api.nvim_buf_set_lines(target_bufnr, 0, 1, false, { "Unsaved needle paragraph" })
  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.api.nvim_win_set_cursor(0, { 1, 10 })

  local result = run_completion(0, 10)
  local item = vim.iter(result.items or {}):find(function(candidate)
    return candidate.command and candidate.label == "Unsaved needle paragraph — target"
  end)
  assert(item, "completion ignored the loaded target buffer")
  accept_completion(item)

  local target_line = child.api.nvim_buf_get_lines(target_bufnr, 0, 1, false)[1]
  assert(target_line:match "^Unsaved needle paragraph %^[0-9a-f]+$", "unsaved target was not updated")
  eq(true, child.api.nvim_get_option_value("modified", { buf = target_bufnr }))
  eq("Old on-disk paragraph", vim.fn.readfile(tostring(child.Obsidian.dir / "target.md"))[1])
end

T["completion"]["does not create a dangling link when the target changes"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[[^^needle",
    ["target.md"] = "A needle paragraph\n\nA needle paragraph",
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.api.nvim_win_set_cursor(0, { 1, 10 })

  local result = run_completion(0, 10)
  local item = vim.iter(result.items or {}):find(function(candidate)
    return candidate.command and candidate.command.arguments[1].target_range.start.line == 2
  end)
  assert(item, "no second duplicate-block completion found")

  vim.fn.writefile(
    { "A needle paragraph", "", "A needle paragraph", "", "A needle paragraph" },
    tostring(child.Obsidian.dir / "target.md")
  )
  accept_completion(item)

  eq("[[^^needle", child.api.nvim_get_current_line())
  eq(5, #vim.fn.readfile(tostring(child.Obsidian.dir / "target.md")))
end

T["completion"]["does not link when the target save fails"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[[^^needle",
    ["target.md"] = "A needle paragraph",
  })
  child.lua [[
    require("obsidian.log").err = function() end
    vim.api.nvim_create_autocmd("BufWritePre", {
      pattern = "target.md",
      callback = function()
        error("expected write failure")
      end,
    })
  ]]

  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.api.nvim_win_set_cursor(0, { 1, 10 })

  local result = run_completion(0, 10)
  local item = vim.iter(result.items or {}):find(function(candidate)
    return candidate.command and candidate.command.command == "obsidian.block_reference_new"
  end)
  assert(item, "no unlabeled block completion found")
  accept_completion(item)

  eq("[[^^needle", child.api.nvim_get_current_line())
  eq("A needle paragraph", vim.fn.readfile(tostring(child.Obsidian.dir / "target.md"))[1])
end

T["completion"]["searches beyond the configured note line cap"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[[^^deep needle",
    ["target.md"] = "First line\n\nDeep needle paragraph",
  })
  child.lua [[Obsidian.opts.search.max_lines = 1]]

  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.api.nvim_win_set_cursor(0, { 1, 15 })

  local result = run_completion(0, 15)
  local item = vim.iter(result.items or {}):find(function(candidate)
    return candidate.command and candidate.label == "Deep needle paragraph — target"
  end)
  assert(item, "block completion stopped at search.max_lines")
end

T["completion"]["avoids generated block ID collisions"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[[^^",
    ["target.md"] = "First paragraph\n\nSecond paragraph",
  })
  child.lua [[
    Obsidian.opts.completion.min_chars = 0
    _G.obsidian_test_sha256 = vim.fn.sha256
    vim.fn.sha256 = function(value)
      return string.rep(vim.endswith(value, ":1") and "b" or "a", 64)
    end
  ]]

  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.api.nvim_win_set_cursor(0, { 1, 4 })
  local result = run_completion(0, 4)
  child.lua [[
    vim.fn.sha256 = _G.obsidian_test_sha256
    _G.obsidian_test_sha256 = nil
  ]]

  local ids = vim
    .iter(result.items or {})
    :filter(function(item)
      return item.command and vim.endswith(item.label, "— target")
    end)
    :map(function(item)
      return item.command.arguments[1].block_id
    end)
    :totable()
  table.sort(ids)
  eq({ "^aaaaaa", "^bbbbbb" }, ids)
end

T["completion"]["preserves trailing whitespace in the target block"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["source.md"] = "[[^^trailing",
    ["target.md"] = "Trailing paragraph  ",
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "source.md"))
  child.api.nvim_win_set_cursor(0, { 1, 12 })
  local result = run_completion(0, 12)
  local item = vim.iter(result.items or {}):find(function(candidate)
    return candidate.command and candidate.label == "Trailing paragraph — target"
  end)
  assert(item, "no trailing-whitespace block completion found")
  accept_completion(item)

  local target_line = vim.iter(vim.fn.readfile(tostring(child.Obsidian.dir / "target.md"))):find(function(line)
    return vim.startswith(line, "Trailing paragraph")
  end)
  assert(target_line, "target paragraph disappeared")
  assert(target_line:match "^Trailing paragraph   %^[0-9a-f]+$", "target whitespace was not preserved")
end

T["completion"]["returns items for tag trigger"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["test.md"] = "#ta",
    ["tagged.md"] = [==[
---
id: tagged
aliases: []
tags:
  - task
---
]==],
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "test.md"))
  child.api.nvim_win_set_cursor(0, { 1, 3 })

  local result = run_completion(0, 3)
  eq("table", type(result))
end

T["completion"]["deduplicates tag casing and combines occurrence counts"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["test.md"] = "#wo",
    ["a.md"] = "#Work",
    ["b.md"] = "#work",
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "test.md"))
  child.api.nvim_win_set_cursor(0, { 1, 3 })

  local result = run_completion(0, 3)
  local matches = vim.tbl_filter(function(item)
    return item.textEdit and item.textEdit.newText:lower() == "#work"
  end, result.items or {})

  eq(1, #matches)
  eq(true, matches[1].documentation.value:find("2 occurrences", 1, true) ~= nil)
end

T["completion"]["isIncomplete is true"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["test.md"] = "[[fo",
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "test.md"))
  child.api.nvim_win_set_cursor(0, { 1, 4 })

  local result = run_completion(0, 4)
  local is_incomplete = result and result.isIncomplete
  eq(true, is_incomplete)
end

T["completion"]["completes tag inside frontmatter tags: list"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["test.md"] = "---\ntags:\n  - ta\n---\n",
    ["tagged.md"] = [==[
---
id: tagged
tags:
  - task
---
]==],
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "test.md"))
  -- Line 3 (1-indexed) "  - ta", cursor after "ta" at byte 6.
  child.api.nvim_win_set_cursor(0, { 3, 6 })

  local result = run_completion(2, 6)
  eq("table", type(result))

  -- Frontmatter form: newText is bare tag (no '#').
  local found = false
  for _, item in ipairs(result.items or {}) do
    if item.textEdit and item.textEdit.newText == "task" then
      found = true
      break
    end
  end
  eq(true, found)
end

local function tag_items(row, col)
  local items = {}
  for _, item in ipairs(run_completion(row, col).items) do
    local key = item.filterText:lower()
    assert(not items[key], "duplicate tag: " .. key)
    items[key] = item
  end
  return items
end

T["completion"]["offers unused tags immediately in live block lists, indented or not"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["test.md"] = "---\ntags: [task]\n---",
    ["tagged.md"] = "---\ntags: [work, other, Task]\n---\n#body #task #project/sub",
  })
  child.cmd("edit " .. tostring(child.Obsidian.dir / "test.md"))
  child.lua [[Obsidian.opts.completion.min_chars = 10]]
  for _, indent in ipairs { "", "  " } do
    local dash = indent .. "- "
    child.api.nvim_buf_set_lines(0, 1, -1, false, {
      "tags:",
      dash .. '"#Work"',
      dash,
      dash .. "OTHER",
      "---",
      "#Body",
    })
    local items = tag_items(3, #dash)
    eq({ "project/sub", "task" }, vim.fn.sort(vim.tbl_keys(items)))
    eq(true, items.task.documentation.value:find("2 occurrences", 1, true) ~= nil)
    accept_completion(items.task)
    eq(dash .. "Task", child.api.nvim_buf_get_lines(0, 3, 4, false)[1])
  end
end

T["completion"]["uses YAML edits for scalar, unindented and inline tags without a minimum prefix"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["test.md"] = "---\ntags:\n---",
    ["tagged.md"] = "#task #work #true",
  })
  child.cmd("edit " .. tostring(child.Obsidian.dir / "test.md"))
  child.lua [[Obsidian.opts.completion.min_chars = 10]]
  accept_completion(tag_items(1, #"tags:").task)
  eq("tags: [ task ]", child.api.nvim_buf_get_lines(0, 1, 2, false)[1])
  child.api.nvim_buf_set_lines(0, 1, -2, false, { "tags: tr" })
  accept_completion(tag_items(1, #"tags: tr")["true"])
  eq('tags: [ "true" ]', child.api.nvim_buf_get_lines(0, 1, 2, false)[1])
  child.api.nvim_buf_set_lines(0, 1, -2, false, { "tags:", "-" })
  accept_completion(tag_items(2, #"-").task)
  eq("- task", child.api.nvim_buf_get_lines(0, 2, 3, false)[1])
  child.api.nvim_buf_set_lines(0, 1, -2, false, { "tags:", "- note", "- ta" })
  local items = tag_items(3, #"- ta")
  eq(nil, items.ta)
  accept_completion(items.task)
  eq("- task", child.api.nvim_buf_get_lines(0, 3, 4, false)[1])
  child.api.nvim_buf_set_lines(0, 1, -2, false, { "tags: [WORK," })
  items = tag_items(1, #"tags: [WORK,")
  eq(nil, items.work)
  eq("task", items.task.textEdit.newText)
  child.api.nvim_buf_set_lines(0, 1, -2, false, { "tags: [WORK, ] # keep" })
  items = tag_items(1, #"tags: [WORK, ")
  eq(nil, items.work)
  accept_completion(items["true"])
  eq('tags: [WORK, "true"] # keep', child.api.nvim_buf_get_lines(0, 1, 2, false)[1])
  child.api.nvim_buf_set_lines(0, 1, -2, false, { "tags: [WORK, tsk]" })
  accept_completion(tag_items(1, #"tags: [WORK, t").task)
  eq("tags: [WORK, task]", child.api.nvim_buf_get_lines(0, 1, 2, false)[1])
end

T["completion"]["returns items for unicode tag trigger in body"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["test.md"] = "#snö",
    ["tagged.md"] = [==[
---
id: tagged
tags:
  - snöw
---
]==],
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "test.md"))
  child.api.nvim_win_set_cursor(0, { 1, 5 })

  local result = run_completion(0, 5)
  eq("table", type(result))

  local found = false
  for _, item in ipairs(result.items or {}) do
    if item.textEdit and item.textEdit.newText == "#snöw" then
      found = true
      break
    end
  end
  eq(true, found)
end

T["completion"]["completes unicode tag inside frontmatter tags: list"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["test.md"] = "---\ntags:\n  - caf\n---\n",
    ["tagged.md"] = [==[
---
id: tagged
tags:
  - café
---
]==],
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "test.md"))
  child.api.nvim_win_set_cursor(0, { 3, 7 })

  local result = run_completion(2, 7)
  eq("table", type(result))

  local found = false
  for _, item in ipairs(result.items or {}) do
    if item.textEdit and item.textEdit.newText == "café" then
      found = true
      break
    end
  end
  eq(true, found)
end

T["completion"]["returns items for CJK tag trigger in body"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["test.md"] = "#中",
    ["tagged.md"] = [==[
---
id: tagged
tags:
  - 中文
---
]==],
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "test.md"))
  -- byte len of "#中" = 1 + 3
  child.api.nvim_win_set_cursor(0, { 1, 4 })

  local result = run_completion(0, 4)
  eq("table", type(result))

  local found = false
  for _, item in ipairs(result.items or {}) do
    if item.textEdit and item.textEdit.newText == "#中文" then
      found = true
      break
    end
  end
  eq(true, found)
end

T["completion"]["completes CJK tag inside frontmatter tags: list"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["test.md"] = "---\ntags:\n  - 中\n---\n",
    ["tagged.md"] = [==[
---
id: tagged
tags:
  - 中文
---
]==],
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "test.md"))
  -- byte len of "  - 中" = 4 + 3 = 7
  child.api.nvim_win_set_cursor(0, { 3, 7 })

  local result = run_completion(2, 7)
  eq("table", type(result))

  local found = false
  for _, item in ipairs(result.items or {}) do
    if item.textEdit and item.textEdit.newText == "中文" then
      found = true
      break
    end
  end
  eq(true, found)
end

T["completion"]["new-note suggestions do not create notes while typing"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["test.md"] = "[[brandnewnote",
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "test.md"))
  child.api.nvim_win_set_cursor(0, { 1, 14 })
  child.lua [[
    _G.obsidian_completion_create_count = 0
    Obsidian.opts.callbacks.create_note = function()
      _G.obsidian_completion_create_count = _G.obsidian_completion_create_count + 1
    end
  ]]

  local result = run_completion(0, 14)
  local create_item = vim.iter(result.items or {}):find(function(item)
    return item.command and item.command.command == "obsidian.write_note"
  end)

  assert(create_item, "no create item found")
  eq(0, child.lua_get "_G.obsidian_completion_create_count")
  -- Create items resolve documentation too, with the "Create: ..." label and
  -- no title (the note does not exist on disk yet).
  local resolved = run_resolve(create_item)
  eq("markdown", resolved.documentation.kind)
  eq(true, resolved.documentation.value:find("Create: ", 1, true) ~= nil)
  eq(nil, resolved.documentation.value:find("**title:**", 1, true))
end

T["completion"]["invalid partial filenames do not prompt during completion"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["test.md"] = "[[bad:name",
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "test.md"))
  child.api.nvim_win_set_cursor(0, { 1, 10 })
  child.lua [[
    Obsidian.opts.note_id_func = function(title)
      return title
    end
    _G.obsidian_completion_input_count = 0
    require("obsidian.api").input = function()
      _G.obsidian_completion_input_count = _G.obsidian_completion_input_count + 1
      return "replacement"
    end
  ]]

  local result = run_completion(0, 10)
  eq(0, child.lua_get "_G.obsidian_completion_input_count")
  eq(
    false,
    vim.iter(result.items or {}):any(function(item)
      return item.command and item.command.command == "obsidian.write_note"
    end)
  )
end

T["completion"]["existing note match sorts before create item for the same title"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["test.md"] = "[[Title",
    ["Title.md"] = [==[
---
id: Title
aliases: []
tags: []
---
Existing note content
]==],
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "test.md"))
  child.api.nvim_win_set_cursor(0, { 1, 7 })

  local result = run_completion(0, 7)
  eq("table", type(result))

  local existing_idx, create_idx
  for i, item in ipairs(result.items or {}) do
    if item.command and item.command.command == "obsidian.write_note" then
      create_idx = i
    elseif item.label == "[[Title]]" then
      existing_idx = i
    end
  end

  assert(existing_idx, "no existing-note item found")
  assert(create_idx, "no create item found")
  assert(existing_idx < create_idx, "existing note item should sort before create item")
end

T["completion"]["daily create command carries daily scope"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["test.md"] = "[[@today",
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "test.md"))
  child.api.nvim_win_set_cursor(0, { 1, 8 })

  local result = run_completion(0, 8)
  local daily_item = vim.iter(result.items or {}):find(function(item)
    return item.command and item.command.command == "obsidian.write_note" and item.command.arguments[2] == "daily"
  end)

  assert(daily_item, "no daily create item found")
end

T["completion"]["does not offer a daily create item when its resolved path exists"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["test.md"] = "[[@today",
    ["redirected.md"] = "Existing note content",
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "test.md"))
  child.api.nvim_win_set_cursor(0, { 1, 8 })
  child.lua [[
    local _, daily_id = require("obsidian.daily").daily_note_path()
    Obsidian.opts.note_id_func = function()
      return "plain-note"
    end
    Obsidian.opts.note_path_func = function(spec)
      if spec.id == daily_id then
        return Obsidian.dir / "redirected.md"
      end
      return (spec.dir / tostring(spec.id)):with_suffix(".md", true)
    end
  ]]

  local result = run_completion(0, 8)
  local create_items = vim.tbl_filter(function(item)
    return item.command and item.command.command == "obsidian.write_note"
  end, result.items or {})

  eq(1, #create_items)
  eq("plain", create_items[1].command.arguments[2])
end

T["completion"]["create_new emits write_note command that writes file"] = function()
  h.mock_vault_contents(child.Obsidian.dir, {
    ["test.md"] = "[[brandnewnote",
  })

  child.cmd("edit " .. tostring(child.Obsidian.dir / "test.md"))
  child.api.nvim_win_set_cursor(0, { 1, 14 })
  child.lua [[
    _G.obsidian_completion_create_count = 0
    _G.obsidian_completion_create_scope = nil
    _G.obsidian_completion_create_event_count = 0
    _G.obsidian_completion_create_event_scope = nil
    Obsidian.opts.callbacks.create_note = function(note, opts)
      _G.obsidian_completion_create_count = _G.obsidian_completion_create_count + 1
      _G.obsidian_completion_create_scope = opts.scope
      note:add_alias "from-callback"
      note:add_tag "from-callback"
    end
    vim.api.nvim_create_autocmd("User", {
      pattern = "ObsidianNoteCreate",
      callback = function(ev)
        _G.obsidian_completion_create_event_count = _G.obsidian_completion_create_event_count + 1
        _G.obsidian_completion_create_event_scope = ev.data.opts.scope
      end,
    })
  ]]

  local result = h.child_await(
    child,
    [[
      local handler = require "obsidian.lsp.handlers.completion"
      handler({
        textDocument = { uri = require("obsidian.compat").uri.from_buf(0) },
        position = { line = 0, character = 14 },
      }, function(_, res)
        vim.schedule(function()
          local ok, result = pcall(function()
            local note_path
            local has_create = false
            for _, item in ipairs((res or {}).items or {}) do
              if item.command and item.command.command == "obsidian.write_note" then
                has_create = true
                local command = vim.json.decode(vim.json.encode(item.command))
                note_path = command.arguments[1].path.filename
                local err = require("obsidian.lsp.commands").execute(command)
                assert(not err, err and err.message)
                break
              end
            end
            return {
              has_create = has_create,
              note_path = note_path,
              contents = table.concat(vim.fn.readfile(note_path), "\n"),
              callback_count = _G.obsidian_completion_create_count,
              callback_scope = _G.obsidian_completion_create_scope,
              event_count = _G.obsidian_completion_create_event_count,
              event_scope = _G.obsidian_completion_create_event_scope,
            }
          end)
          if ok then
            done(result)
          else
            done({ error = result })
          end
        end)
      end)
    ]],
    { desc = "completion create command" }
  )
  if result.error then
    error(result.error)
  end
  eq(true, result.has_create)
  local note_path = result.note_path
  eq("string", type(note_path))
  eq(1, vim.fn.filereadable(note_path))
  eq(1, result.callback_count)
  eq("plain", result.callback_scope)
  eq(1, result.event_count)
  eq("plain", result.event_scope)
  assert(result.contents:find "from%-callback", "callback changes were not written")
end

T["completion"]["suppresses triggers in shared document exclusions"] = function()
  child.api.nvim_buf_set_lines(0, 0, -1, false, {
    "```",
    "[[hidden",
    "#tag",
    "[^foot",
    "```",
  })
  child.lua [[
    local bufnr = vim.api.nvim_get_current_buf()
    local function request(row, text)
      return {
        bufnr = bufnr,
        line = row,
        character = #text,
        cursor_before_line = text,
        cursor_after_line = "",
      }
    end
    _G.excluded_completion_results = {
      require("obsidian.completion.refs").can_complete(request(1, "[[hidden")),
      require("obsidian.completion.tags").can_complete(request(2, "#tag")),
      require("obsidian.completion.footnotes").can_complete(request(3, "[^foot")),
    }
  ]]
  eq({ false, false, false }, child.lua_get [[_G.excluded_completion_results]])
end

return T
