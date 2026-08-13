local M = require "obsidian.note"
local h = dofile "tests/helpers.lua"
local T = h.temp_vault
local api = require "obsidian.api"
local Path = require "obsidian.path"
local fs = require "obsidian.fs"
local builtin = require "obsidian.builtin"

local new_set, eq, not_eq, has_error =
  MiniTest.new_set, MiniTest.expect.equality, MiniTest.expect.no_equality, MiniTest.expect.error

local function with_close_failure(run)
  local real_open = io.open
  rawset(io, "open", function(path, mode)
    local file, err = real_open(path, mode)
    if not file then
      return nil, err
    end

    return {
      write = function(_, contents)
        return file:write(contents)
      end,
      close = function()
        local ok, close_err = file:close()
        if ok then
          return nil, "injected close failure"
        end
        return ok, close_err
      end,
    }
  end)

  local ok, err = xpcall(run, debug.traceback)
  rawset(io, "open", real_open)
  if not ok then
    error(err, 0)
  end
end

T["new"] = new_set()
T["new"]["should be able to be initialize directly"] = function()
  local note = M.new("FOO", { "foo", "foos" }, { "bar" })
  eq(note.id, "FOO")
  eq(note.aliases[1], "foo")
  eq(true, M.is_note_obj(note))
end

T["new"]["proxies reserved fields through metadata"] = function()
  local note = M.new("FOO", { "foo" }, { "bar" }, Obsidian.dir / "note.md")

  eq(nil, rawget(note, "id"))
  eq(nil, rawget(note, "aliases"))
  eq(nil, rawget(note, "tags"))
  eq("FOO", note.metadata.id)
  eq(note.metadata.aliases, note.aliases)
  eq(note.metadata.tags, note.tags)

  note.id = "edited-id"
  note.metadata.aliases[1] = "edited-alias"
  note:add_tag "new-tag"

  eq("edited-id", note.metadata.id)
  eq("edited-alias", note.aliases[1])
  eq({ "bar", "new-tag" }, note.metadata.tags)

  note.metadata.id = nil
  eq("note", note.id)
end

T["from_cache"] = new_set()
T["from_cache"]["uses cached metadata without reading the file"] = function()
  local note = M.from_cache(Obsidian.dir / "missing" / "note.md", {
    id = "cached-id",
    aliases = { "Alias" },
    tags = { "tag" },
    properties = { custom = "value" },
  })

  eq("cached-id", note.id)
  eq("Alias", note.aliases[1])
  eq("tag", note.tags[1])
  eq("value", note.metadata.custom)
  eq(nil, rawget(note, "contents"))
end

T["from_cache"]["uses the filename stem when no ID is cached"] = function()
  local note = M.from_cache(Obsidian.dir / "missing" / "note.md", {})
  eq("note", note.id)
end

T["from_cache"]["does not expose incomplete sections from cached headings"] = function()
  local row = {
    headings = {
      { header = "First H1", anchor = "#first-h1", level = 1, line = 3 },
      { header = "Nested", anchor = "#nested", level = 2, line = 5 },
    },
  }
  local original = vim.deepcopy(row)
  local note = M.from_cache(Obsidian.dir / "missing" / "note.md", row)

  eq(nil, note.sections)
  eq(nil, rawget(note, "contents"))
  eq(nil, rawget(note, "__contents"))
  eq(original, row)
end

T["from_cache"]["does not put partial sections into a buffer note"] = function()
  local path = tostring(Obsidian.dir / "buffer.md")
  local bufnr = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_name(bufnr, path)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { "# Fresh heading", "Body" })
  vim.b[bufnr].note = M.from_cache(path, { headings = { { header = "Old heading", level = 1, line = 1 } } })

  local note = M.from_buffer(bufnr)
  eq(nil, note.sections)
  local out = require("obsidian.resolvers").default_note_preview { scope = "lsp.completion", note = note }
  eq(true, out:find("**title:** Fresh heading", 1, true) ~= nil)

  local parsed = M.from_buffer(bufnr, { collect_sections = true })
  eq(nil, parsed.sections[1].header)
  eq("Fresh heading", parsed.sections[2].header)
  eq(true, parsed.sections[2].range ~= nil and parsed.sections[2].content_range ~= nil)
  vim.api.nvim_buf_delete(bufnr, { force = true })
end

T["from_cache"]["serializes edited reserved fields without changing the cache row"] = function()
  local row = {
    id = "cached-id",
    aliases = { "Alias" },
    tags = { "tag" },
    properties = { id = "cached-id", aliases = { "Alias" }, tags = { "tag" }, custom = { "value" } },
  }
  local original_row = vim.deepcopy(row)
  local note = M.from_cache(Obsidian.dir / "missing" / "note.md", row)

  eq({
    id = "cached-id",
    aliases = { "Alias" },
    tags = { "tag" },
    custom = { "value" },
  }, note.metadata)
  note.id = "edited-id"
  note:add_alias "New alias"
  note:add_tag "new-tag"
  note.metadata.custom[1] = "edited-value"

  eq({
    id = "edited-id",
    aliases = { "Alias", "New alias" },
    tags = { "tag", "new-tag" },
    custom = { "edited-value" },
  }, note:frontmatter())
  eq(original_row, row)
end

T["create"] = new_set()
T["create"]["should run configured callback with default scope"] = function()
  local calls = 0
  Obsidian.opts.callbacks.create_note = function(note, opts)
    calls = calls + 1
    eq("plain", opts.scope)
    note:add_tag "created"
  end

  local note = M.create { id = "Foo" }

  eq(1, calls)
  eq("created", note.tags[1])
  Obsidian.opts.callbacks.create_note = nil
end

T["create"]["should trigger create autocmd with note data"] = function()
  local calls = 0
  local group = vim.api.nvim_create_augroup("obsidian_test_note_create", { clear = true })
  vim.api.nvim_create_autocmd("User", {
    group = group,
    pattern = "ObsidianNoteCreate",
    callback = function(ev)
      calls = calls + 1
      eq("plain", ev.data.opts.scope)
      eq("table", type(ev.data.note))
    end,
  })

  M.create { id = "Foo" }

  eq(1, calls)
  vim.api.nvim_del_augroup_by_id(group)
end

T["create"]["should prompt for replacement filename with invalid name as default"] = function()
  local orig_input = api.input
  api.input = function(prompt, opts)
    eq("Enter filename", prompt)
    eq("bad:name", opts.default)
    return "good name"
  end

  local note = M.create { id = "bad:name", verbatim = true }

  api.input = orig_input
  eq("good name", note.id)
end

T["create"]["should allow invalid filenames when global is set"] = function()
  local orig_allow_invalid_names = vim.g.obsidian_allow_invalid_names
  vim.g.obsidian_allow_invalid_names = true

  local note = M.create { id = "bad:name", verbatim = true }

  vim.g.obsidian_allow_invalid_names = orig_allow_invalid_names
  eq("bad:name", note.id)
end

T["rename"] = new_set()
T["rename"]["should reject invalid filenames"] = function()
  local note = M.new("Foo", {}, {}, Obsidian.dir / "Foo.md")
  local log = require "obsidian.log"
  local orig_err = log.err
  local got_err
  log.err = function() end

  note:rename("bad:name", { apply = false }, function(err)
    got_err = err
  end)

  log.err = orig_err
  eq('Invalid filename "bad:name": contains forbidden character: ":"', got_err)
end

T["rename"]["should honor new_path when the stem is unchanged"] = function()
  local note = M.new("Foo", {}, {}, Obsidian.dir / "Foo.md")
  local rename = require "obsidian.note.rename"
  local orig_build_edit = rename.build_edit
  local destination = tostring(Obsidian.dir / "moved" / "Foo.md")
  local got_path

  rename.build_edit = function(_, _, opts, callback)
    got_path = opts.new_path
    callback(nil, nil)
  end

  note:rename("Foo", {
    apply = false,
    check_unique = false,
    new_path = destination,
    update_buffers = false,
  }, function() end)

  rename.build_edit = orig_build_edit
  eq(destination, got_path)
end

local function from_str(str, path, opts)
  return M.from_lines(vim.iter(vim.split(str, "\n")), path, opts)
end

local foo = [[---
id: foo
aliases:
 - foo
 - Foo
tags: []
---

# foo

This is some content.]]

-- local foo_bar = [[---
-- id: foo
-- aliases:
--   - foo
--   - Foo
--   - Foo Bar
-- tags: []
-- ---
--
-- # foo
--
-- This is some content.]]

-- T["save"]["should be able to save to file"] = function()
--   local note = from_str(foo, "foo.md")
--   note:add_alias "Foo Bar"
--   -- TODO: save to another location is weird, it is not move, because obj still has old path.
--   note:save {
--     path = "./tests/fixtures/notes/foo_bar.md",
--     insert_frontmatter = true,
--     update_content = function(a)
--       return a
--     end,
--   }
--   local lines = vim.fn.readfile "./tests/fixtures/notes/foo_bar.md"
--   eq(foo_bar, table.concat(lines, "\n"))
-- end

T["save"] = new_set()

T["save"]["should be able to save a new note"] = function()
  local note = M.new("FOO", {}, {}, "/tmp/" .. builtin.zettel_id() .. ".md")
  note:save()
  eq(true, note.path:exists())
  vim.fn.delete(note.path.filename)
  eq(false, note.path:exists())
end

T["save"]["should create new files with trailing newline"] = function()
  local note = M.new("FOO", { "foo" }, {}, "/tmp/" .. builtin.zettel_id() .. ".md")
  note.title = "Foo"
  note:save()

  local file = io.open(tostring(note.path), "rb")
  local content = file:read "*all"
  file:close()

  -- Verify the file ends with a newline character.
  eq("\n", content:sub(-1))

  vim.fn.delete(note.path.filename)
end

T["save"]["should preserve eol status"] = function()
  local temp_path = "/tmp/" .. builtin.zettel_id() .. ".md"
  fs.write_file(temp_path, "# Test\n\nContent here\n")

  local note = M.from_file(temp_path)
  note:save()

  -- Verify the trailing newline is still present.
  local file = io.open(temp_path, "rb")
  file:seek("end", -1)
  eq("\n", file:read(1))
  file:close()

  vim.fn.delete(temp_path)
end

T["save"]["should preserve noeol status"] = function()
  local temp_path = "/tmp/" .. builtin.zettel_id() .. ".md"
  fs.write_file(temp_path, "# Test\n\nContent here")

  local note = M.from_file(temp_path)
  note:save()

  -- Verify the trailing newline is still absent.
  local file = io.open(temp_path, "rb")
  file:seek("end", -1)
  not_eq("\n", file:read(1))
  file:close()

  vim.fn.delete(temp_path)
end

T["save"]["should preserve unsaved changes in an open buffer"] = function()
  local temp_path = "/tmp/" .. builtin.zettel_id() .. ".md"
  fs.write_file(temp_path, "original\n")
  local note = M.from_file(temp_path)

  vim.cmd.edit(vim.fn.fnameescape(temp_path))
  local bufnr = vim.api.nvim_get_current_buf()
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { "original", "unsaved change" })
  eq(true, vim.bo[bufnr].modified)

  note:save()

  eq({ "original", "unsaved change" }, vim.fn.readfile(temp_path))
  eq({ "original", "unsaved change" }, vim.api.nvim_buf_get_lines(bufnr, 0, -1, false))
  eq(false, vim.bo[bufnr].modified)

  vim.cmd "bwipeout!"
  vim.fn.delete(temp_path)
end

T["save"]["keeps the source buffer dirty when the file cannot be closed"] = function()
  local temp_path = "/tmp/" .. builtin.zettel_id() .. ".md"
  fs.write_file(temp_path, "original\n")
  local note = M.from_file(temp_path)

  vim.cmd.edit(vim.fn.fnameescape(temp_path))
  local bufnr = vim.api.nvim_get_current_buf()
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { "original", "unsaved change" })

  with_close_failure(function()
    has_error(function()
      note:save()
    end, "injected close failure")
  end)

  eq({ "original", "unsaved change" }, vim.api.nvim_buf_get_lines(bufnr, 0, -1, false))
  eq(true, vim.bo[bufnr].modified)

  vim.cmd "bwipeout!"
  vim.fn.delete(temp_path)
end

T["save"]["should not error on :checktime when save path contains regex-special characters"] = function()
  -- Regression: the old code passed `save_path.filename` as a string to
  -- `:checktime`, which treats it as a Vim regex pattern. Paths with `[`,
  -- `]`, `*`, etc. (legal in note filenames, e.g. `[[wiki]] title.md`)
  -- would raise E94 even when a buffer was loaded for the exact path.
  local path = "/tmp/" .. builtin.zettel_id() .. " [draft].md"
  local note = M.new("FOO", {}, {}, path)
  note:save()

  vim.cmd.edit(vim.fn.fnameescape(path))

  note:save() -- must not raise E94

  vim.cmd "bwipeout!"
  vim.fn.delete(path)
end

T["delete"] = new_set()

T["delete"]["should delete the note file by default"] = function()
  local note = M.create { id = "delete-me", verbatim = true }
  note:write()
  local path = tostring(note.path)

  local result = note:delete { confirm_backlinks = false, confirm_attachments = false }

  eq(true, result.deleted)
  eq(nil, vim.uv.fs_stat(path))
end

T["delete"]["should abort when backlink confirmation is declined"] = function()
  local old_confirm = api.confirm
  local prompt
  local note = M.create { id = "target", verbatim = true }
  note:write()
  h.write("[[target]]", Obsidian.dir / "ref.md")

  api.confirm = function(p)
    prompt = p
    return "No"
  end

  local result = note:delete { confirm_attachments = false }

  api.confirm = old_confirm
  eq(true, result.cancelled)
  eq(true, note.path:exists())
  eq("'target' is referenced in 1 place(s). Delete anyway?", prompt)
end

T["delete"]["should prompt for linked attachments"] = function()
  local old_confirm = api.confirm
  local attachments_dir = Obsidian.dir / "attachments"
  attachments_dir:mkdir()
  local attachment_path = attachments_dir / "image.png"
  h.write("image", attachment_path)
  h.write("![[image.png]]", Obsidian.dir / "with-attachment.md")
  local note = M.from_file(Obsidian.dir / "with-attachment.md")
  local prompt

  api.confirm = function(p)
    prompt = p
    return "Yes"
  end

  local result = note:delete { confirm_backlinks = false }

  api.confirm = old_confirm
  eq(true, result.deleted)
  eq("Note contains attachment 'image.png'. Delete it too?", prompt)
  eq(1, #result.attachments)
  eq(true, result.attachments[1].deleted)
  eq(false, attachment_path:exists())
  eq(false, note.path:exists())
end

T["write"] = new_set()

T["write"]["preserves Unicode and dotted frontmatter keys when saving a buffer"] = function()
  local path = Obsidian.dir / "note.md"
  local properties = { "criação: 2024-01-01", "título: Foo", "chain.type: stuff" }
  h.write("---\n" .. table.concat(properties, "\n") .. "\n---\nBody", path)

  vim.cmd.edit(vim.fn.fnameescape(tostring(path)))
  vim.cmd "write"
  vim.cmd "bwipeout"

  local saved = h.read(path)
  eq(true, vim.list_contains(saved, "id: note")) -- Confirm that :write rewrote the frontmatter.
  for _, property in ipairs(properties) do
    eq(true, vim.list_contains(saved, property), { fail_reason = "Missing frontmatter line: " .. property })
  end
end

T["write"]["should not add default frontmatter template when frontmatter is disabled"] = function()
  Obsidian.opts.frontmatter.enabled = false

  local note = M.create { id = "Foo", template = Obsidian.opts.note.template }
  note:write()

  local saved_note = M.from_file(note.path)
  eq(false, saved_note.has_frontmatter)
end

T["write"]["should not call frontmatter function when frontmatter is disabled"] = function()
  local calls = 0
  Obsidian.opts.frontmatter.enabled = false
  Obsidian.opts.frontmatter.func = function()
    calls = calls + 1
    return { id = "SHOULD_NOT_BE_WRITTEN" }
  end

  local note = M.create { id = "Foo" }
  note:write()

  eq(0, calls)
  local saved_note = M.from_file(note.path)
  eq(false, saved_note.has_frontmatter)
end

T["write"]["should preserve explicit template frontmatter when frontmatter is disabled"] = function()
  Obsidian.opts.frontmatter.enabled = false
  h.write("---\ncustom: true\n---\nBody", Obsidian.dir / "templates" / "custom.md")

  local note = M.create { id = "Foo", template = "custom.md" }
  note:write()

  local lines = h.read(note.path)
  eq("---", lines[1])
  eq("custom: true", lines[2])
  eq("---", lines[3])
  eq("Body", lines[4])
end

T["add_alias"] = new_set()

T["add_alias"]["should be able to add an alias"] = function()
  local note = from_str(foo, "foo.md")
  eq(#note.aliases, 2)
  note:add_alias "Foo Bar"
  eq(#note.aliases, 3)
end

T["from_lines"] = new_set()

T["from_lines"]["buffer notes reuse their parsed document and always load all lines"] = function()
  local bufnr = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_name(bufnr, tostring(Obsidian.dir / "full_buffer.md"))
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { "---", "id: x", "---", "body" })
  local note = M.from_buffer(bufnr, { max_lines = 1 })
  eq(nil, rawget(note, "frontmatter_end_line"))
  eq(require("obsidian.document").get(bufnr), note:parsed_document())
  eq({ "---", "id: x", "---", "body" }, note.contents)

  Obsidian.opts.search.max_lines = 1
  eq({ "---", "id: x", "---", "body" }, api.current_note(bufnr).contents)
  vim.api.nvim_buf_delete(bufnr, { force = true })
end

T["from_lines"]["deprecated frontmatter end line is lazy and follows the document"] = function()
  local closed = M.from_lines { "---", "tags: [one]", "---", "body" }
  eq(nil, rawget(closed, "frontmatter_end_line"))
  eq(nil, rawget(closed, "__document"))
  eq(3, closed.frontmatter_end_line)
  eq(3, closed.frontmatter_end_line)
  eq(nil, rawget(closed, "frontmatter_end_line"))
  eq(true, rawget(closed, "__document") ~= nil)

  local unfinished = M.from_lines { "---", "tags: one" }
  eq(nil, unfinished.frontmatter_end_line)
  eq({}, unfinished:body_lines())
  eq(nil, M.from_lines({ "body" }).frontmatter_end_line)
end

T["from_lines"]["should work from a lines"] = function()
  local note = from_str(foo, "foo.md")
  eq(note.id, "foo")
  eq(note.aliases[1], "foo")
  eq(note.aliases[2], "Foo")
  eq({ id = "foo", aliases = { "foo", "Foo" }, tags = {} }, note.metadata)
  eq(note:fname(), "foo.md")
  eq(true, note.has_frontmatter)
  eq(#note.tags, 0)
end

T["from_lines"]["uses configured frontmatter fields as identifiers"] = function()
  Obsidian.opts.note.identifiers = { "id", "aliases", "title", "citekey" }
  local note =
    from_str("---\nid: 12345678\naliases: [short]\ntitle: foo bar\ncitekey: [doe2026, 42]\n---\nBody", "12345678.md")

  eq({ "12345678", "short", "foo bar", "doe2026", "42" }, note:identifiers())
  eq({ "12345678", "short", "foo bar", "doe2026", "42", "12345678.md" }, note:reference_ids())
end

T["from_lines"]["does not use unconfigured frontmatter fields as identifiers"] = function()
  local note = from_str("---\ntitle: foo bar\n---\nBody", "12345678.md")
  eq({ "12345678" }, note:identifiers())
  eq({ "12345678", "12345678.md" }, note:reference_ids())
end

local note_with_headers = [[---
id: note_with_a_bunch_of_headers
---

# Header 1

## Sub header 1 A

# Header 2

## Sub header 2 A

## Sub header 3 A]]

--- Strip the `section` references so anchors can be compared with `eq`.
---@param anchor obsidian.note.HeaderAnchor|?
local function anchor_fields(anchor)
  if anchor == nil then
    return nil
  end
  return {
    anchor = anchor.anchor,
    line = anchor.line,
    header = anchor.header,
    level = anchor.level,
    parent = anchor_fields(anchor.parent),
  }
end

T["from_lines"]["should be able to collect anchor links"] = function()
  local note = from_str(note_with_headers, "anchors.md", {
    collect_anchor_links = true,
  })
  eq(note.id, "note_with_a_bunch_of_headers")
  not_eq(note.anchor_links, nil)
  eq({
    anchor = "#header-1",
    line = 5,
    header = "Header 1",
    level = 1,
  }, anchor_fields(note.anchor_links["#header-1"]))
  eq({
    anchor = "#sub-header-1-a",
    line = 7,
    header = "Sub header 1 A",
    level = 2,
    parent = anchor_fields(note.anchor_links["#header-1"]),
  }, anchor_fields(note.anchor_links["#sub-header-1-a"]))
  eq({
    anchor = "#header-2",
    line = 9,
    header = "Header 2",
    level = 1,
  }, anchor_fields(note.anchor_links["#header-2"]))
  eq({
    anchor = "#sub-header-2-a",
    line = 11,
    header = "Sub header 2 A",
    level = 2,
    parent = anchor_fields(note.anchor_links["#header-2"]),
  }, anchor_fields(note.anchor_links["#sub-header-2-a"]))
  eq({
    anchor = "#sub-header-3-a",
    line = 13,
    header = "Sub header 3 A",
    level = 2,
    parent = anchor_fields(note.anchor_links["#header-2"]),
  }, anchor_fields(note.anchor_links["#sub-header-3-a"]))
  eq({
    anchor = "#header-2#sub-header-3-a",
    line = 13,
    header = "Sub header 3 A",
    level = 2,
    parent = anchor_fields(note.anchor_links["#header-2"]),
  }, anchor_fields(note.anchor_links["#header-2#sub-header-3-a"]))
  eq({
    anchor = "#header-1",
    line = 5,
    header = "Header 1",
    level = 1,
  }, anchor_fields(note:resolve_anchor_link "#header-1"))
  eq({
    anchor = "#header-1",
    line = 5,
    header = "Header 1",
    level = 1,
  }, anchor_fields(note:resolve_anchor_link "#Header 1"))
end

T["from_lines"]["should collect sections with full ranges for anchors"] = function()
  local note = from_str(note_with_headers, "anchors.md", {
    collect_anchor_links = true,
  })
  not_eq(nil, note.sections)
  -- preamble + 5 headers
  eq(6, #note.sections)
  eq(nil, note.sections[1].header)

  local h1 = note.anchor_links["#header-1"].section
  -- "# Header 1" (line 5) through "## Sub header 1 A" content (line 7), i.e. until "# Header 2".
  eq({ start_row = 4, start_col = 0, end_row = 7, end_col = 0 }, h1.range)
  eq({ start_row = 4, start_col = 0, end_row = 5, end_col = 0 }, h1.heading_range)

  local h2 = note.anchor_links["#header-2"].section
  -- "# Header 2" (line 9) through the last sub header (line 13).
  eq({ start_row = 8, start_col = 0, end_row = 13, end_col = 0 }, h2.range)
  eq(h2, note.anchor_links["#sub-header-2-a"].section.parent)
end

T["from_lines"]["should resolve anchor locations to full section ranges"] = function()
  local note = from_str(note_with_headers, "anchors.md", {
    collect_anchor_links = true,
  })
  local section = assert(note:resolve_section "#header-2")
  eq(note.anchor_links["#header-2#sub-header-3-a"].section, note:resolve_section "#Header 2#Sub Header 3 A")
  eq(nil, note:resolve_section "#missing")
  local location = note:_location(section.range)
  eq({
    start = { line = 8, character = 0 },
    ["end"] = { line = 13, character = 0 },
  }, location.range)
end

T["from_lines"]["should collect setext header anchors"] = function()
  local note = from_str("Title\n=====\n\nBody", "setext.md", {
    collect_anchor_links = true,
  })

  eq({
    anchor = "#title",
    line = 1,
    header = "Title",
    level = 1,
  }, anchor_fields(note.anchor_links["#title"]))
  eq({
    start = { line = 0, character = 0 },
    ["end"] = { line = 4, character = 0 },
  }, note:_location(note:resolve_section("#title").range).range)
end

local note_with_blocks = [[---
id: note_with_a_bunch_of_blocks
---

This is a block ^1234

And another block ^hello-world]]

T["from_lines"]["should be able to collect blocks"] = function()
  local note = from_str(note_with_blocks, "blocks.md", { collect_blocks = true })
  not_eq(nil, note.blocks)
  eq({
    id = "^1234",
    line = 5,
    block = "This is a block ^1234",
  }, {
    id = note.blocks["^1234"].id,
    line = note.blocks["^1234"].line,
    block = note.blocks["^1234"].block,
  })
  eq({
    id = "^hello-world",
    line = 7,
    block = "And another block ^hello-world",
  }, {
    id = note.blocks["^hello-world"].id,
    line = note.blocks["^hello-world"].line,
    block = note.blocks["^hello-world"].block,
  })
  -- Each block carries the paragraph it lives in as a section.
  eq({ start_row = 4, start_col = 0, end_row = 5, end_col = 0 }, note.blocks["^1234"].section.range)
  eq({ start_row = 6, start_col = 0, end_row = 7, end_col = 0 }, note.blocks["^hello-world"].section.range)
end

T["from_lines"]["should map block ids to the referenced paragraph"] = function()
  local note = from_str("text ^123", "block-inline.md", { collect_blocks = true })
  eq({ start_row = 0, start_col = 0, end_row = 1, end_col = 0 }, note.blocks["^123"].section.range)

  note = from_str("text\ntext2\n^123", "block-multiline.md", { collect_blocks = true })
  eq({ start_row = 0, start_col = 0, end_row = 3, end_col = 0 }, note.blocks["^123"].section.range)

  note = from_str("text\ntext2\n\n^123", "block-standalone.md", { collect_blocks = true })
  eq(note.blocks["^123"].section, note:resolve_section "#^123")
  eq(nil, note:resolve_section "#^missing")
  eq({ start_row = 0, start_col = 0, end_row = 2, end_col = 0 }, note.blocks["^123"].section.range)
end

T["from_lines"]["should work from a file w/o frontmatter"] = function()
  local note = from_str("# Hey there", "note_without_frontmatter.md")
  eq(note.id, "note_without_frontmatter")
  eq(nil, note.metadata.id)
  eq(#note.aliases, 0)
  eq(#note.tags, 0)
  not_eq(note:fname(), nil)
  eq(false, note.has_frontmatter)
end

T["body_lines"] = new_set()

T["body_lines"]["should return full contents when no frontmatter"] = function()
  local note = from_str("# Title\n\nBody line", "no_frontmatter.md", { load_contents = true })
  eq({ "# Title", "", "Body line" }, note:body_lines())
end

T["body_lines"]["should return contents after frontmatter"] = function()
  local note = from_str("---\nid: test\n---\n\nBody line 1\n\nBody line 2", "with_frontmatter.md", {
    load_contents = true,
  })
  eq({ "", "Body line 1", "", "Body line 2" }, note:body_lines())
end

T["merge"] = new_set()

T["merge"]["should merge aliases, tags, and metadata"] = function()
  local base_note = from_str(
    [[---
id: self
aliases:
   - alpha
tags:
   - one
foo: bar
---]],
    "self.md"
  )
  local other_note = from_str(
    [[---
aliases:
   - beta
tags:
   - two
foo: baz
extra:
   - 1
   - 2
---]],
    "other.md"
  )

  base_note:merge(other_note)

  eq(true, base_note:has_alias "beta")
  eq(true, base_note:has_tag "two")
  eq({ "bar", "baz" }, base_note.metadata.foo)
  eq({ 1, 2 }, base_note.metadata.extra)
end

T["merge"]["should do nothing when other has no frontmatter"] = function()
  local base_note = from_str("---\nfoo: bar\n---", "self.md", { load_contents = true })
  local other_note = from_str("Just body", "other.md", { load_contents = true })

  base_note:merge(other_note)

  eq("bar", base_note.metadata.foo)
end

T["merge"]["should merge into note with no frontmatter"] = function()
  local base_note = from_str("Just body content", "self.md", { load_contents = true })
  local other_note = from_str(
    [[---
aliases:
   - beta
tags:
   - two
foo: baz
---]],
    "other.md"
  )

  base_note:merge(other_note)

  eq(true, base_note:has_alias "beta")
  eq(true, base_note:has_tag "two")
  eq("baz", base_note.metadata.foo)
  eq(true, base_note.has_frontmatter)
end

T["from_file"] = new_set()

T["from_file"]["should work from a README"] = function()
  local note = M.from_file "README.md"
  eq(note.id, "README")
  eq(#note.tags, 0)
  eq(note:fname(), "README.md")
  eq(false, note:should_save_frontmatter())
end

T["from_file"]["strips CR line endings from frontmatter source lines"] = function()
  local temp_path = "/tmp/" .. builtin.zettel_id() .. ".md"
  fs.write_file(temp_path, "---\r\nbody: |\r\n  text  \r\n---\r\n")

  local note = M.from_file(temp_path)
  local element = note.frontmatter_elements[1]

  eq("text  ", note.metadata.body)
  eq(8, element.range.end_col)

  vim.fn.delete(temp_path)
end

T["from_file"]["keeps the same line limit as from_lines"] = function()
  local path = vim.fn.tempname() .. ".md"
  fs.write_file(path, "first\nsecond\nthird\n")

  local opts = { max_lines = 1 }
  local note = M.from_file(path, opts)
  local expected = M.from_lines({ "first", "second", "third" }, path, opts)
  vim.fn.delete(path)
  eq(expected.raw_contents, note.raw_contents)
end

T["_is_frontmatter_boundary()"] = function()
  eq(true, M._is_frontmatter_boundary "---")
  eq(true, M._is_frontmatter_boundary "----")
end

--- @type obsidian.config.CustomTemplateOpts
local zettelConfig = {
  notes_subdir = "/custom/path/to/zettels",
  note_id_func = function()
    return "hummus"
  end,
}

T["_get_note_creation_opts"] = new_set {
  hooks = {
    pre_case = function()
      Obsidian.opts.templates.customizations = {
        Zettel = zettelConfig,
      }
    end,
  },
}

T["_get_note_creation_opts"]["should not load customizations for non-existent templates"] = function()
  local spec = M._get_creation_opts { template = "zettel" }

  eq(spec.notes_subdir, Obsidian.opts.notes_subdir)
  eq(spec.note_id_func, Obsidian.opts.note_id_func)
  eq(spec.new_notes_location, Obsidian.opts.new_notes_location)
end

T["_get_note_creation_opts"]["should load customizations for existing template"] = function()
  local temp_template = api.templates_dir() / "zettel"
  vim.fn.writefile({}, tostring(temp_template))

  local spec = assert(M._get_creation_opts { template = "zettel" })

  eq(spec.notes_subdir, zettelConfig.notes_subdir)
  eq(spec.note_id_func, zettelConfig.note_id_func)
end

T["_get_note_creation_opts"]["should fallback to global note_id_func if customization omits it"] = function()
  local partialConfig = {
    notes_subdir = "partials",
  }
  Obsidian.opts.templates.customizations = {
    Partial = partialConfig,
  }
  local temp_template = api.templates_dir() / "Partial"
  vim.fn.writefile({}, tostring(temp_template))
  local spec = assert(M._get_creation_opts { template = "Partial" })
  eq(spec.notes_subdir, "partials")
  eq(spec.note_id_func, Obsidian.opts.note_id_func)
end

T["new_note_path"] = new_set()

T["new_note_path"]['should only append one ".md" at the end of the path'] = function()
  Obsidian.opts.note_path_func = function(spec)
    return (spec.dir / "foo-bar-123"):with_suffix ".md.md.md"
  end

  -- Okay to set `id` and `dir` to default values because `note_path_func` is set
  local path = M._generate_path("", Path:new())
  eq(Path:new() / "foo-bar-123.md", path) -- TODO: ?
end

T["resolve_id_path"] = new_set {
  hooks = {
    pre_case = function()
      Obsidian.opts.note_id_func = function(id)
        if not id then
          id = ""
          for _ = 1, 4 do
            id = id .. string.char(math.random(65, 90))
          end
          return id
        end
        return id
      end
    end,
  },
}

T["resolve_id_path"]["should parse a id that's a partial path and generate new ID"] = function()
  local id, path = M._resolve_id_path {
    id = "notes/Foo",
  }
  eq(id, "Foo")
  eq(Path.new(Obsidian.dir) / "notes" / "Foo.md", path)

  id, path = M._resolve_id_path {
    id = "notes/New Title",
  }
  eq("New Title", id)
  eq(Path.new(Obsidian.dir) / "notes" / "New Title.md", path)
end

T["resolve_id_path"]["should interpret relative directories relative to vault root."] = function()
  local id, path = M._resolve_id_path {
    id = "Foo",
    dir = "new-notes",
  }
  eq(id, "Foo")
  eq(path, Path.new(Obsidian.dir) / "new-notes" / "Foo.md")
end

T["resolve_id_path"]["should ignore boundary whitespace when parsing a title"] = function()
  local id, path = M._resolve_id_path {
    id = "notes/Foo  ",
  }
  eq(id, "Foo")
  eq(tostring(path), tostring(Path.new(Obsidian.dir) / "notes" / "Foo.md"))
end

T["resolve_id_path"]["should keep whitespace within a path when parsing an id"] = function()
  local id, path = M._resolve_id_path {
    id = "notes/Foo Bar.md",
  }
  eq(id, "Foo Bar")
  eq(tostring(path), tostring(Path.new(Obsidian.dir) / "notes" / "Foo Bar.md"))
end

T["resolve_id_path"]["should keep allow decimals in ID"] = function()
  local id, path = M._resolve_id_path {
    id = "johnny.decimal",
    dir = "notes",
  }
  eq(id, "johnny.decimal")
  eq(tostring(Path.new(Obsidian.dir) / "notes" / "johnny.decimal.md"), tostring(path))
end

T["resolve_id_path"]["should generate a new id when the id is just a folder"] = function()
  local id, path = M._resolve_id_path { id = "notes/" }
  eq(#id, 4)
  eq(tostring(path), tostring(Path.new(Obsidian.dir) / "notes" / (id .. ".md")))
end

T["resolve_id_path"]["should respect configured 'note_path_func'"] = function()
  Obsidian.opts.note_path_func = function(spec)
    return (spec.dir / "foo-bar-123"):with_suffix ".md"
  end

  local id, path = M._resolve_id_path { id = "New Note" }
  eq("New Note", id)
  eq(Path.new(Obsidian.dir) / "foo-bar-123.md", path)
end

T["resolve_id_path"]["should reject an invalid filename generated by 'note_path_func'"] = function()
  Obsidian.opts.note_path_func = function(spec)
    return spec.dir / "bad:name.md"
  end

  local ok, err = pcall(M._resolve_id_path, { id = "valid-name" })

  eq(false, ok)
  eq(true, tostring(err):find('invalid note filename "bad:name": contains forbidden character: ":"', 1, true) ~= nil)
end

T["resolve_id_path"]["should accept an invalid id sanitized by 'note_path_func'"] = function()
  Obsidian.opts.note_path_func = function(spec)
    return spec.dir / spec.id:gsub(":", "-")
  end

  local id, path = M._resolve_id_path { id = "bad:name", verbatim = true }

  eq("bad:name", id)
  eq(Path.new(Obsidian.dir) / "bad-name.md", path)
end

T["resolve_id_path"]["should use creation options from the source workspace"] = function()
  local other = Path.temp { suffix = "-obsidian-other" }
  other:mkdir { parents = true }
  other = other:resolve { strict = true }
  local workspace = require("obsidian.workspace").new {
    name = "other",
    path = other,
    strict = true,
    overrides = {
      notes_subdir = "other-notes",
      new_notes_location = "notes_subdir",
      note_id_func = function()
        return "other-id"
      end,
      note_path_func = function(spec)
        return spec.dir / (spec.id .. "-other")
      end,
    },
  }
  Obsidian.workspaces[#Obsidian.workspaces + 1] = workspace

  local id, path = M._resolve_id_path { id = "Foo", source_path = other / "Source.md" }

  eq("other-id", id)
  eq(other / "other-notes" / "other-id-other.md", path)
  vim.fn.delete(tostring(other), "rf")
end

T["resolve_id_path"]["should validate a source note against its own workspace"] = function()
  local other = Path.temp { suffix = "-obsidian-other" }
  local source_dir = other / "topic"
  source_dir:mkdir { parents = true }
  other = other:resolve { strict = true }
  source_dir = other / "topic"
  local source = source_dir / "Source.md"
  vim.fn.writefile({}, tostring(source))
  local workspace = require("obsidian.workspace").new {
    name = "other",
    path = other,
    strict = true,
    overrides = {
      new_notes_location = "current_dir",
      note_id_func = function(id)
        return id
      end,
    },
  }
  Obsidian.workspaces[#Obsidian.workspaces + 1] = workspace

  local _, path = M._resolve_id_path { id = "Foo", source_path = source }

  eq(source_dir / "Foo.md", path)
  vim.fn.delete(tostring(other), "rf")
end

T["resolve_id_path"]["should ensure result of 'note_path_func' always has '.md' suffix"] = function()
  Obsidian.opts.note_path_func = function(spec)
    return spec.dir / "foo-bar-123"
  end

  local id, path = M._resolve_id_path {
    id = "New Note",
  }
  eq("New Note", id)
  eq(Path.new(Obsidian.dir) / "foo-bar-123.md", path)
end

T["resolve_id_path"]["should ensure result of 'note_path_func' is always an absolute path and within provided directory"] = function()
  Obsidian.opts.note_path_func = function(_)
    return "foo-bar-123.md"
  end

  (Obsidian.dir / "notes"):mkdir { exist_ok = true }

  local id, path = M._resolve_id_path {
    id = "New Note",
    dir = Obsidian.dir / "notes",
  }
  eq("New Note", id)
  eq(Path.new(Obsidian.dir) / "notes" / "foo-bar-123.md", path)
end

T["resolve_id_path"]["should use cwd for non-note buffers when cwd is in vault"] = function()
  local previous_cwd = vim.fn.getcwd()
  local notes_dir = Obsidian.dir / "notes"
  local stale_dir = Obsidian.dir / "stale"
  notes_dir:mkdir { exist_ok = true }
  stale_dir:mkdir { exist_ok = true }

  vim.cmd.edit(tostring(stale_dir / "Previous.md"))
  vim.cmd "enew!"
  vim.cmd("cd " .. vim.fn.fnameescape(tostring(notes_dir)))

  local id, path = M._resolve_id_path { id = "Foo" }

  vim.cmd("cd " .. vim.fn.fnameescape(previous_cwd))
  eq("Foo", id)
  eq(notes_dir / "Foo.md", path)
end

T["resolve_id_path"]["should prefer current note directory over cwd"] = function()
  local previous_cwd = vim.fn.getcwd()
  local notes_dir = Obsidian.dir / "notes"
  local other_dir = Obsidian.dir / "other"
  notes_dir:mkdir { exist_ok = true }
  other_dir:mkdir { exist_ok = true }

  local current_note = notes_dir / "Current.md"
  vim.fn.writefile({}, tostring(current_note))
  vim.cmd("edit " .. vim.fn.fnameescape(tostring(current_note)))
  vim.cmd("cd " .. vim.fn.fnameescape(tostring(other_dir)))

  local id, path = M._resolve_id_path { id = "Foo" }

  vim.cmd("cd " .. vim.fn.fnameescape(previous_cwd))
  vim.cmd "enew!"
  eq("Foo", id)
  eq(notes_dir / "Foo.md", path)
end

T["resolve_id_path"]["should not use cwd when current buffer is a daily note"] = function()
  local previous_cwd = vim.fn.getcwd()
  Obsidian.opts.daily_notes.folder = "daily"
  local daily_dir = Obsidian.dir / "daily"
  local other_dir = Obsidian.dir / "other"
  daily_dir:mkdir { exist_ok = true }
  other_dir:mkdir { exist_ok = true }

  local current_note = daily_dir / "Today.md"
  vim.fn.writefile({}, tostring(current_note))
  vim.cmd("edit " .. vim.fn.fnameescape(tostring(current_note)))
  vim.cmd("cd " .. vim.fn.fnameescape(tostring(other_dir)))

  local id, path = M._resolve_id_path { id = "Foo" }

  vim.cmd("cd " .. vim.fn.fnameescape(previous_cwd))
  vim.cmd "enew!"
  eq("Foo", id)
  eq(Obsidian.dir / "Foo.md", path)
end

T["format_link"] = new_set()

T["format_link"]["should respect link.style"] = function()
  (Obsidian.dir / "notes"):mkdir { exist_ok = true }
  local note = from_str(foo, Obsidian.dir / "notes/foo.md")

  Obsidian.opts.link.style = "wiki"
  eq("[[foo]]", note:format_link { label = "foo" })

  Obsidian.opts.link.style = "markdown"
  eq("[foo](foo.md)", note:format_link { label = "foo" })
end

T["format_link"]["wiki should include label only when different from raw basename"] = function()
  (Obsidian.dir / "notes"):mkdir { exist_ok = true }
  local note = from_str(foo, Obsidian.dir / "notes/foo-bar.md")

  Obsidian.opts.link.style = "wiki"
  Obsidian.opts.link.format = "shortest"

  eq("[[foo-bar]]", note:format_link { label = "foo-bar" })
  eq("[[foo-bar|Foo Bar]]", note:format_link { label = "Foo Bar" })
end

T["format_link"]["should respect custom link formatter callbacks"] = function()
  (Obsidian.dir / "notes"):mkdir { exist_ok = true }
  local note = from_str(foo, Obsidian.dir / "notes/foo.md")

  Obsidian.opts.link.style = function(opts)
    return "W:" .. tostring(opts.path)
  end
  eq("W:foo.md", note:format_link())
end

T["format_link"]["opts.format should override global link.format"] = function()
  (Obsidian.dir / "notes"):mkdir { exist_ok = true }
  local note = from_str(foo, Obsidian.dir / "notes/foo.md")

  Obsidian.opts.link.format = "absolute"
  eq("[[foo]]", note:format_link { format = "shortest", label = "foo" })
  eq("[[notes/foo|foo]]", note:format_link { format = "absolute", label = "foo" })
end

T["format_link"]["relative format should fallback to vault root when current note dir is unavailable"] = function()
  Obsidian.opts.link.format = "relative"
  local notes = Obsidian.dir / "notes"
  notes:mkdir { exist_ok = true }
  vim.cmd "enew!"
  local note = from_str(foo, notes / "foo.md")

  eq("[[notes/foo|foo]]", note:format_link { label = "foo" })
end

T["format_link"]["wiki should respect link.format"] = function()
  -- default to link.style = "shortest"
  (Obsidian.dir / "notes"):mkdir { exist_ok = true }
  local note = from_str("", Obsidian.dir / "notes/foo.md")
  eq("[[foo]]", note:format_link())
  Obsidian.opts.link.format = "absolute"
  eq("[[notes/foo|foo]]", note:format_link())

  Obsidian.opts.link.format = "relative"

  local subfolder = Obsidian.dir / "notes" / "sub"
  subfolder:mkdir { exist_ok = true }

  vim.cmd.edit(tostring(subfolder / "Current.md"))
  eq("[[../foo|foo]]", note:format_link())

  local bar_note = from_str("", Obsidian.dir / "notes/sub/bar.md")
  eq("[[sub/bar|bar]]", bar_note:format_link { dir = Obsidian.dir / "notes" })
  vim.cmd "enew!"
end

T["format_link"]["markdown should respect link.format"] = function()
  -- default to link.style = "shortest"
  Obsidian.opts.link.style = "markdown"
  (Obsidian.dir / "notes"):mkdir { exist_ok = true }
  local note = from_str("", Obsidian.dir / "notes/foo.md")
  eq("[foo](foo.md)", note:format_link())
  Obsidian.opts.link.format = "absolute"
  eq("[foo](notes/foo.md)", note:format_link())

  Obsidian.opts.link.format = "relative"

  local subfolder = Obsidian.dir / "notes" / "sub"
  subfolder:mkdir { exist_ok = true }

  vim.cmd.edit(tostring(subfolder / "Current.md"))
  eq("[foo](../foo.md)", note:format_link())

  vim.cmd.edit(tostring(Obsidian.dir / "notes/Other.md"))
  local bar_note = from_str("", Obsidian.dir / "notes/sub/bar.md")
  eq("[bar](sub/bar.md)", bar_note:format_link())
  vim.cmd "enew!"
end

T["frontmatter_lines"] = new_set()

T["frontmatter_lines"]["respects opts.frontmatter.sort over parsed key order"] = function()
  -- Regression test for #818: when a note already has frontmatter, the parsed
  -- key order was being assigned to the same `order` local, silently
  -- overwriting the user's configured `opts.frontmatter.sort`.
  local prev_sort = Obsidian.opts.frontmatter.sort
  local prev_func = Obsidian.opts.frontmatter.func
  Obsidian.opts.frontmatter.sort = { "id", "aliases", "start", "created", "modified", "tags" }
  Obsidian.opts.frontmatter.func = function(note)
    local out = { tags = note.tags }
    if note.metadata ~= nil and not vim.tbl_isempty(note.metadata) then
      for k, v in pairs(note.metadata) do
        out[k] = v
      end
    end
    return out
  end

  local note = from_str [[---
tags:
  - foo
created: 2026-05-20
start: morning
---

# n
]]
  local current_lines = { "---", "tags:", "  - foo", "created: 2026-05-20", "start: morning", "---" }
  local lines = note:frontmatter_lines(current_lines)

  local function find(key)
    for i, line in ipairs(lines) do
      if line:match("^" .. key .. ":") then
        return i
      end
    end
    return nil
  end
  local start_i, created_i, tags_i = find "start", find "created", find "tags"
  eq(true, start_i < created_i)
  eq(true, created_i < tags_i)

  Obsidian.opts.frontmatter.sort = prev_sort
  Obsidian.opts.frontmatter.func = prev_func
end

T["display_info"] = new_set()

T["display_info"]["should include the title line when given"] = function()
  local note = M.new("foo", { "Foo" }, { "bar" }, "/tmp/vault/foo.md")
  local info = note:display_info { title = "Some Title" }
  eq(true, info:find("**title:** Some Title", 1, true) ~= nil)
  -- Title is the most identifying info, so it comes right after the path.
  local path_i = assert(info:find("**path:**", 1, true))
  local title_i = assert(info:find("**title:**", 1, true))
  local id_i = assert(info:find("**id:**", 1, true))
  eq(true, path_i < title_i and title_i < id_i)
end

T["display_info"]["should omit the title line when not given"] = function()
  local note = M.new("foo", { "Foo" }, { "bar" })
  eq(nil, note:display_info({}):find("**title:**", 1, true))
end

T["display_info"]["should omit an empty title"] = function()
  local note = M.new("foo", { "Foo" }, { "bar" })
  eq(nil, note:display_info({ title = "  " }):find("**title:**", 1, true))
end

return T
