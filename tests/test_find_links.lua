local h = dofile "tests/helpers.lua"
local T, child = h.child_vault()
local eq = MiniTest.expect.equality

local function setup_cache()
  child.lua [[require("obsidian.cache").setup { enabled = true, backend = "memory" }]]
  h.child_wait(child, [[return require("obsidian.cache").is_ready()]], { desc = "cache ready" })
end

-- Lua code (run inside child) that scans all cached notes for mentions of self_symbols.
-- Returns a list of { text, lnum } tables.
local scan_incoming_lua = [[
  (function()
    local ls    = require "obsidian.note.link_suggestion"
    local Note  = require "obsidian.note"
    local cache = require "obsidian.cache"

    local current_path = vim.api.nvim_buf_get_name(0)
    local all_symbols  = ls.symbols(current_path, { include_current = true })
    local self_symbols = {}
    for _, sym in ipairs(all_symbols) do
      for _, tp in ipairs(sym.target_paths) do
        if vim.fs.normalize(tp) == vim.fs.normalize(current_path) then
          self_symbols[#self_symbols + 1] = sym
          break
        end
      end
    end

    local function scan_note(path)
      local raw_file = io.open(path, "r")
      if not raw_file then return {} end
      local raw_content = raw_file:read "*a"
      raw_file:close()
      local has_candidate = false
      for _, sym in ipairs(self_symbols) do
        if raw_content:lower():find(sym.text_lower, 1, true) then
          has_candidate = true ; break
        end
      end
      if not has_candidate then return {} end
      local ok_note, other_note = pcall(Note.from_file, path)
      if not ok_note then return {} end
      local fm_end = other_note.frontmatter_end_line or 1
      local source_dir = vim.fs.dirname(vim.fs.normalize(path))
      local code_fence = nil
      local results = {}
      for row = fm_end, #other_note.contents do
        local line = other_note.contents[row]
        local fence = line:match "^%s*(```+)" or line:match "^%s*(~~~+)"
        if fence then
          if not code_fence then code_fence = fence
          elseif fence:sub(1,1) == code_fence:sub(1,1) and #fence >= #code_fence then code_fence = nil end
        elseif not code_fence then
          local sug = ls.find_in_line(line, row, self_symbols, function(p) return vim.uv.fs_stat(p) ~= nil end, source_dir)
          for _, s in ipairs(sug) do
            results[#results + 1] = { text = s.text, col = s.range.start_col, lnum = s.range.start_row + 1 }
          end
        end
      end
      return results
    end

    local results = {}
    for path, _ in pairs(cache.notes.all()) do
      if vim.fs.normalize(path) ~= vim.fs.normalize(current_path) then
        vim.list_extend(results, scan_note(path))
      end
    end
    return results
  end)()
]]

-- ---------------------------------------------------------------------------
-- Outgoing unlinked mentions
-- ---------------------------------------------------------------------------

T["find_outgoing"] = MiniTest.new_set()

T["find_outgoing"]["finds plain-text mention of another note"] = function()
  local root = child.Obsidian.dir
  -- Note stem is "target" which becomes the symbol; source mentions "target" in plain text
  h.write("# Target\n", root / "target.md")
  h.write("# Source\n\nI refer to target in plain text.\n", root / "source.md")
  child.cmd("edit " .. tostring(root / "source.md"))
  setup_cache()

  local suggestions = child.lua_get [[
    (function()
      local api  = require "obsidian.api"
      local ls   = require "obsidian.note.link_suggestion"
      local note = api.current_note(0, { max_lines = vim.api.nvim_buf_line_count(0) })
      local sug  = ls.find(note)
      return vim.tbl_map(function(s) return s.text end, sug)
    end)()
  ]]

  local found = false
  for _, text in ipairs(suggestions) do
    if text:lower() == "target" then
      found = true
      break
    end
  end
  eq(true, found)
end

T["find_outgoing"]["quick switch recognizes configured identifiers"] = function()
  local root = child.Obsidian.dir
  h.write("---\ntitle: foo bar\n---\nBody", root / "12345678.md")
  h.write("[[foo bar]] [[missing]]", root / "source.md")
  child.lua [[Obsidian.opts.note.identifiers = { "id", "aliases", "title" }]]
  setup_cache()

  child.lua [[
    local picker = require "obsidian.picker"
    local original_select = picker.select
    picker.select = function(values) _G.picked_values = values end
    assert(require("obsidian.cache").find_files { query = "FOO" })
    _G.title_entries = _G.picked_values
    assert(require("obsidian.cache").find_files { show_existing_only = false })
    _G.all_entries = _G.picked_values
    picker.select = original_select
  ]]
  local entries = child.lua_get [[_G.title_entries]]
  eq(1, #entries)
  eq("12345678 | foo bar", entries[1].text)
  eq(tostring(root / "12345678.md"), entries[1].filename)
  local all = child.lua_get [[_G.all_entries]]
  eq(
    false,
    vim.iter(all):any(function(entry)
      return entry.text == "foo bar" and entry.user_data.missing
    end)
  )
  eq(
    true,
    vim.iter(all):any(function(entry)
      return entry.text == "missing" and entry.user_data.missing
    end)
  )
end

T["find_outgoing"]["rebuilds cached symbols when configured identifiers change"] = function()
  local root = child.Obsidian.dir
  h.write("---\ntitle: Custom Title\n---\n", root / "target.md")
  h.write("# Source\n", root / "source.md")
  child.cmd("edit " .. tostring(root / "source.md"))
  setup_cache()

  local has_title = [[
    vim.iter(require("obsidian.note.link_suggestion").symbols(vim.api.nvim_buf_get_name(0)))
      :any(function(symbol) return symbol.text == "Custom Title" end)
  ]]
  eq(false, child.lua_get(has_title))
  child.lua [[table.insert(Obsidian.opts.note.identifiers, "title")]]
  eq(true, child.lua_get(has_title))
  child.lua [[table.remove(Obsidian.opts.note.identifiers)]]
  eq(false, child.lua_get(has_title))
end

T["find_outgoing"]["applies selected target without reopening target picker"] = function()
  local root = child.Obsidian.dir
  h.write("# Target\n", root / "target.md")
  child.lua [[vim.fn.mkdir(tostring(Obsidian.dir / "nested"), "p")]]
  h.write("# Target\n", root / "nested" / "target.md")
  h.write("# Source\n\nTarget appears here.\n", root / "source.md")
  child.cmd("edit " .. tostring(root / "source.md"))
  setup_cache()

  local result = child.lua [[
    local picker = require "obsidian.picker"
    local original_select = picker.select
    local prompts = {}
    picker.select = function(items, opts, callback)
      prompts[#prompts + 1] = opts.prompt
      callback { items[1] }
    end

    require("obsidian.actions").link_suggestions()
    vim.wait(1000, function()
      return #prompts >= 2
    end)
    picker.select = original_select

    return {
      prompts = prompts,
      lines = vim.api.nvim_buf_get_lines(0, 0, -1, false),
    }
  ]]

  eq({ "Outgoing link targets", "Outgoing locations" }, result.prompts)
  local content = table.concat(result.lines, "\n")
  assert(content:find("%[%[", 1, false), "selected mention should be converted to a link: " .. content)
  assert(content:find("target", 1, true), "link should reference selected target")
end

T["find_outgoing"]["applies multiple locations from right to left"] = function()
  local root = child.Obsidian.dir
  h.write("# Target\n", root / "target.md")
  h.write("# Source\n\nTarget, then Target.\n", root / "source.md")
  child.cmd("edit " .. tostring(root / "source.md"))
  setup_cache()

  local content = child.lua [[
    local picker = require "obsidian.picker"
    local original_select = picker.select
    local calls = 0
    picker.select = function(items, _, callback)
      calls = calls + 1
      callback(calls == 1 and { items[1] } or items)
    end

    require("obsidian.actions").link_suggestions()
    vim.wait(1000, function()
      return calls >= 2
    end)
    picker.select = original_select
    return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
  ]]

  eq(true, content:find("Target, then Target.", 1, true) == nil, content)
end

T["find_outgoing"]["skips already-linked text"] = function()
  local root = child.Obsidian.dir
  h.write("# Target\n", root / "target.md")
  h.write("# Source\n\nAlready linked: [[target]] and also Target in plain.\n", root / "source.md")
  child.cmd("edit " .. tostring(root / "source.md"))
  setup_cache()

  local suggestion_texts = child.lua_get [[
    (function()
      local api  = require "obsidian.api"
      local ls   = require "obsidian.note.link_suggestion"
      local note = api.current_note(0, { max_lines = vim.api.nvim_buf_line_count(0) })
      local sug  = ls.find(note)
      return vim.tbl_map(function(s) return s.text end, sug)
    end)()
  ]]

  for _, text in ipairs(suggestion_texts) do
    assert(not text:find "%[%[", "should not suggest text inside a wikilink: " .. text)
  end
end

T["find_outgoing"]["skips text inside fenced code block"] = function()
  local root = child.Obsidian.dir
  h.write("# Go\n", root / "go.md")
  h.write("# Source\n\n```\nGo is mentioned here\n```\n\nOutside the fence.\n", root / "source.md")
  child.cmd("edit " .. tostring(root / "source.md"))
  setup_cache()

  local suggestions = child.lua_get [[
    (function()
      local api  = require "obsidian.api"
      local ls   = require "obsidian.note.link_suggestion"
      local note = api.current_note(0, { max_lines = vim.api.nvim_buf_line_count(0) })
      return ls.find(note)
    end)()
  ]]

  -- The code fence body is on row index 3 (0-indexed). No suggestion should come from there.
  for _, sug in ipairs(suggestions) do
    assert(sug.range.start_row ~= 3, "suggestion should not come from inside code fence (row 3)")
  end
end

T["find_outgoing"]["skips inline code spans"] = function()
  local root = child.Obsidian.dir
  h.write("# MyNote\n", root / "mynote.md")
  h.write("# Source\n\nUse `MyNote` in code and MyNote outside.\n", root / "source.md")
  child.cmd("edit " .. tostring(root / "source.md"))
  setup_cache()

  local count = child.lua_get [[
    (function()
      local api  = require "obsidian.api"
      local ls   = require "obsidian.note.link_suggestion"
      local note = api.current_note(0, { max_lines = vim.api.nvim_buf_line_count(0) })
      local sug  = ls.find(note)
      local n = 0
      for _, s in ipairs(sug) do
        if s.text:lower() == "mynote" then n = n + 1 end
      end
      return n
    end)()
  ]]

  eq(1, count)
end

-- ---------------------------------------------------------------------------
-- Incoming unlinked mentions (scan logic via link_suggestion directly)
-- ---------------------------------------------------------------------------

T["find_incoming"] = MiniTest.new_set()

T["find_incoming"]["scans other notes for plain-text mentions"] = function()
  local root = child.Obsidian.dir
  h.write("# Alpha\n", root / "alpha.md")
  h.write("# Beta\n\nAlpha is referenced here.\n", root / "beta.md")
  child.cmd("edit " .. tostring(root / "alpha.md"))
  setup_cache()

  local found = child.lua_get(scan_incoming_lua)

  eq(1, #found)
  eq("Alpha", found[1].text)
end

T["find_incoming"]["matches aliases of current note"] = function()
  local root = child.Obsidian.dir
  h.write('---\naliases: ["Al"]\n---\n# Alpha\n', root / "alpha.md")
  h.write("# Beta\n\nAl is a short name.\n", root / "beta.md")
  child.cmd("edit " .. tostring(root / "alpha.md"))
  setup_cache()

  local found = child.lua_get(scan_incoming_lua)

  local found_alias = false
  for _, r in ipairs(found) do
    if r.text == "Al" then
      found_alias = true
    end
  end
  eq(true, found_alias)
end

T["find_incoming"]["filters same-name symbols to the current note path"] = function()
  local root = child.Obsidian.dir
  child.lua [[vim.fn.mkdir(tostring(Obsidian.dir / "history"), "p")]]
  h.write("# Alpha\n", root / "alpha.md")
  h.write("# Alpha\n", root / "history" / "alpha.md")
  child.cmd("edit " .. tostring(root / "alpha.md"))
  setup_cache()

  local symbols = child.lua_get [[
    (function()
      local path = vim.api.nvim_buf_get_name(0)
      return require("obsidian.note.link_suggestion").symbols_for_path(path)
    end)()
  ]]

  eq(1, #symbols)
  eq("alpha", symbols[1].text_lower)
  eq({ tostring(root / "alpha.md") }, symbols[1].target_paths)
end

T["find_incoming"]["applies multiple locations in one file from right to left"] = function()
  local root = child.Obsidian.dir
  h.write("# Alpha\n", root / "alpha.md")
  h.write("# Beta\n\nAlpha, then Alpha.\n", root / "beta.md")
  child.cmd("edit " .. tostring(root / "alpha.md"))
  setup_cache()

  local lines = child.lua [[
    local picker = require "obsidian.picker"
    local original_select = picker.select
    local called = false
    local picker_opts
    picker.select = function(items, _, callback)
      called = true
      picker_opts = _
      callback(items)
    end
    require("obsidian.actions").backlink_suggestions()
    vim.wait(1000, function()
      return called
    end)
    picker.select = original_select
    return {
      lines = vim.fn.readfile(vim.fs.joinpath(tostring(Obsidian.dir), "beta.md")),
      has_selection_mappings = picker_opts.selection_mappings ~= nil,
      buffers = vim.tbl_map(function(bufnr)
        return { name = vim.api.nvim_buf_get_name(bufnr), lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false) }
      end, vim.api.nvim_list_bufs()),
    }
  ]]

  local content = table.concat(lines.lines, "\n")
  eq(false, lines.has_selection_mappings)
  eq(true, content:lower():find("alpha, then alpha.", 1, true) == nil, vim.inspect(lines))
end

T["find_incoming"]["does not match text inside existing wikilinks"] = function()
  local root = child.Obsidian.dir
  h.write("# Alpha\n", root / "alpha.md")
  -- beta.md already links to Alpha — only the plain "Alpha" word should be surfaced
  h.write("# Beta\n\n[[Alpha]] and raw Alpha text.\n", root / "beta.md")
  child.cmd("edit " .. tostring(root / "alpha.md"))
  setup_cache()

  local found = child.lua_get(scan_incoming_lua)

  -- Only 1 result: the plain "Alpha" word, not the one inside [[Alpha]]
  eq(1, #found)
end

return T
