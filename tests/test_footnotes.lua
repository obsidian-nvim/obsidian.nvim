local footnotes = require "obsidian.footnotes"
local obs = require "obsidian"
local note = obs.note
local footnote = obs.markdown.footnote
local Range = require "obsidian.range"

local new_set, eq = MiniTest.new_set, MiniTest.expect.equality

local T = new_set()

---@param lines string[]
---@return integer bufnr
local function make_buf(lines)
  local bufnr = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
  return bufnr
end

T["marker, ID and definition text have separate half-open byte ranges"] = function()
  local buf = make_buf { "é[^ñ][^ñ]", "[^ñ]:  本 [^b]", "[^ñ]:" }
  local items = note.footnotes(buf, { id = "ñ" })
  eq(4, #items)
  eq("reference", items[1].role)
  eq(Range.new(0, 2, 0, 7), items[1].range)
  eq(Range.new(0, 4, 0, 6), items[1].id_range)
  eq(items[2], footnote.at(buf, { row = 0, col = 7 }))
  eq(items[3], footnote.at(buf, { row = 1, col = 4 }))
  eq(nil, footnote.at(buf, { row = 1, col = 5 }))
  eq("definition", items[3].role)
  eq("本 [^b]", items[3].text)
  eq(Range.new(1, 8, 1, 16), items[3].text_range)
  eq("", items[4].text)
  eq({ items[3], items[4] }, note.footnotes(buf, { role = "definition" }))
  eq("b", note.footnotes(buf, { role = "reference" })[3].id)
end

T["rename and query agree about exclusions and wiki links"] = function()
  local lines = {
    "---",
    'title: "[^src]"',
    "---",
    "`[^src]` %% [^src] %%",
    "[[^src]] [[^dst]]",
    "yes![^src] and [^src]",
    "[^src]: note",
  }
  local buf = make_buf(lines)
  eq(3, #note.footnotes(buf))
  eq(nil, footnote.at(buf, { row = 4, col = 3 }))
  note.rename_footnote(buf, "src", "dst")
  lines[6], lines[7] = "yes![^dst] and [^dst]", "[^dst]: note"
  eq(lines, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
end

T["insert allows unresolved references but not invalid or duplicate definitions"] = function()
  local buf = make_buf { "[^src]", "  " }
  eq(true, note.insert_footnote(buf, { id = "src", text = "one\ntwo" }))
  eq(false, note.insert_footnote(buf, { id = "src", text = "other" }))
  eq(false, note.insert_footnote(buf, { id = "bad name", text = "other" }))
  eq({ "[^src]", "  ", "[^src]: one", "    two" }, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
end

T["picker preserves duplicate values, reuses its preview and rejects stale choices"] = function()
  local buf = make_buf { "[^x]: same", "[^x]: same" }
  local picker = require "obsidian.picker"
  local original = picker.select
  local defs, opts, choose
  picker.select = function(items, options, callback)
    defs, opts, choose = items, options, callback
  end
  local selected
  note.pick_footnote({ bufnr = buf }, function(def)
    selected = def or false
  end)
  picker.select = original
  local first = opts.preview_item(defs[1])
  local second = opts.preview_item(defs[2])
  eq(first.buf, second.buf)
  eq({ 2, 0 }, second.pos)
  vim.api.nvim_buf_delete(first.buf, { force = true })
  choose { defs[2] }
  eq(1, selected.range.start_row)
  vim.api.nvim_buf_set_lines(buf, 0, 0, false, { "shift" })
  choose { defs[2] }
  eq(false, selected)
end

T["empty and cancelled picks return nil without moving the cursor"] = function()
  local buf = make_buf { "claim[^src]" }
  local cursor = vim.api.nvim_win_get_cursor(0)
  local calls = 0
  local function on_choice(def)
    eq(nil, def)
    calls = calls + 1
  end
  note.pick_footnote({ bufnr = buf }, on_choice)
  eq(1, calls)
  local picker = require "obsidian.picker"
  local original = picker.select
  picker.select = function(_, _, choose)
    choose {}
  end
  note.pick_footnote({ bufnr = make_buf { "[^src]: definition" } }, on_choice)
  picker.select = original
  eq(2, calls)
  eq(cursor, vim.api.nvim_win_get_cursor(0))
end

T["parse_definition"] = function()
  local id, text = footnotes.parse_definition "[^1]: the footnote"
  eq("1", id)
  eq("the footnote", text)

  id, text = footnotes.parse_definition "[^long-note]:no space"
  eq("long-note", id)
  eq("no space", text)

  eq(nil, footnotes.parse_definition "claim[^1] not a definition")
  eq(nil, footnotes.parse_definition "[^1] missing colon")
end

T["definitions"] = function()
  local bufnr = make_buf {
    "claim[^1]",
    "",
    "[^1]: first",
    "[^two]: second",
  }
  local defs = footnotes.definitions(bufnr)
  eq(2, #defs)
  eq({ id = "1", lnum = 3, text = "first" }, defs[1])
  eq({ id = "two", lnum = 4, text = "second" }, defs[2])
end

T["find_refs"] = function()
  local bufnr = make_buf {
    "claim[^1] and again[^1]",
    "",
    "[^1]: first",
  }
  local refs = footnotes.find_refs(bufnr, "1")
  eq(3, #refs)
  eq({ lnum = 1, start_col = 5, end_col = 9 }, refs[1])
  eq({ lnum = 1, start_col = 19, end_col = 23 }, refs[2])
  eq({ lnum = 3, start_col = 0, end_col = 4 }, refs[3])
end

T["insert_definition"] = function()
  local bufnr = make_buf { "claim[^1]" }
  footnotes.insert_definition(bufnr, "1", "the footnote")
  eq({ "claim[^1]", "", "[^1]: the footnote" }, vim.api.nvim_buf_get_lines(bufnr, 0, -1, false))

  -- Add a blank line before each newly inserted definition.
  footnotes.insert_definition(bufnr, "2", "another")
  eq({ "claim[^1]", "", "[^1]: the footnote", "", "[^2]: another" }, vim.api.nvim_buf_get_lines(bufnr, 0, -1, false))
end

T["pick uses picker.select with preview"] = function()
  local bufnr = make_buf {
    "claim[^1]",
    "",
    "[^1]: the footnote",
  }
  vim.api.nvim_set_current_buf(bufnr)

  local picker = require "obsidian.picker"
  local original_select = picker.select
  local select_items, select_opts
  picker.select = function(items, opts, on_choice)
    select_items, select_opts = items, opts
    on_choice { items[1] }
  end

  footnotes.pick(bufnr)
  picker.select = original_select

  eq(1, #select_items)
  eq("[^1]: the footnote", select_opts.format_item(select_items[1]))

  local preview = select_opts.preview_item(select_items[1])
  eq({ 3, 0 }, preview.pos)
  eq("[^1]: the footnote", vim.api.nvim_buf_get_lines(preview.buf, 2, 3, false)[1])
  eq("wipe", vim.bo[preview.buf].bufhidden)

  -- Selecting jumps to the definition line.
  eq({ 3, 0 }, vim.api.nvim_win_get_cursor(0))
end

T["definitions and refs ignore document exclusions"] = function()
  local bufnr = make_buf {
    "```",
    "coded[^1]",
    "[^1]: hidden",
    "```",
    "%% [^1] %%",
    "shown[^1]",
    "[^1]: visible",
  }
  eq({ { id = "1", lnum = 7, text = "visible" } }, footnotes.definitions(bufnr))
  eq({
    { lnum = 6, start_col = 5, end_col = 9 },
    { lnum = 7, start_col = 0, end_col = 4 },
  }, footnotes.find_refs(bufnr, "1"))
end

return T
