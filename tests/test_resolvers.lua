local Note = require "obsidian.note"
local docs = require "obsidian.completion.docs"
local resolvers = require "obsidian.resolvers"

local new_set, eq = MiniTest.new_set, MiniTest.expect.equality

local T = new_set()

--- Build an in-memory note whose contents were not parsed (like cache-built
--- notes with lazily loaded contents).
---@param lines string[]
---@return obsidian.Note
local function raw_note(lines)
  local note = Note.new("foo", {}, {}, "/tmp/vault/foo.md")
  note.contents = lines
  return note
end

T["default_note_preview"] = new_set()

T["default_note_preview"]["resolves the title from frontmatter metadata"] = function()
  local note = raw_note { "---", "tags: []", "---", "# H1 Heading" }
  note.metadata = { title = "Metadata Title" }
  local out = resolvers.default_note_preview { scope = "lsp.completion", note = note }
  eq(true, out:find("**title:** Metadata Title", 1, true) ~= nil)
end

T["default_note_preview"]["resolves the title from the first H1 section"] = function()
  local note = Note.new("foo", {}, {}, "/tmp/vault/foo.md")
  note.sections = {
    { header = nil, level = nil, anchor = nil },
    { header = "Intro", level = 1, anchor = "#intro" },
    { header = "Nested", level = 2, anchor = "#intro#nested" },
  }
  -- No contents at all: the title comes from the sections alone.
  local out = resolvers.default_note_preview { scope = "lsp.completion", note = note }
  eq(true, out:find("**title:** Intro", 1, true) ~= nil)
end

T["default_note_preview"]["skips sub-headings when looking for the H1 section"] = function()
  local note = Note.new("foo", {}, {}, "/tmp/vault/foo.md")
  note.sections = {
    { header = "Only H2", level = 2, anchor = "#only-h2" },
  }
  note.contents = { "# Real Title" }
  local out = resolvers.default_note_preview { scope = "lsp.completion", note = note }
  eq(nil, out:find("Only H2", 1, true))
  eq(true, out:find("**title:** Real Title", 1, true) ~= nil)
end

T["default_note_preview"]["uses cached H1 without exposing sections or loading the file"] = function()
  local note = Note.from_cache("/nonexistent/vault/note.md", {
    headings = {
      { header = "H2", level = 2, line = 1 },
      { header = "Cached H1", level = 1, line = 3 },
      { header = "Later H1", level = 1, line = 5 },
    },
  })
  local out = resolvers.default_note_preview { scope = "lsp.completion", note = note }
  eq(true, out:find("**title:** Cached H1", 1, true) ~= nil)
  eq(nil, note.sections)
  eq(nil, rawget(note, "contents"))
  eq(nil, rawget(note, "__contents"))
end

T["default_note_preview"]["truncates the displayed cached title"] = function()
  local note = Note.from_cache("/nonexistent/vault/note.md", {
    headings = { { header = string.rep("界", 100), level = 1, line = 1 } },
  })
  local out = resolvers.default_note_preview { scope = "lsp.completion", note = note }
  local title = out:match "%*%*title:%*%* ([^\n]*)"
  eq(80, vim.fn.strchars(title))
  eq(true, vim.endswith(title, "…"))
  eq(nil, rawget(note, "__contents"))
end

T["default_note_preview"]["prefers loaded content to stale cached headings"] = function()
  local note = Note.from_cache("/nonexistent/vault/note.md", {
    headings = { { header = "Old H1", level = 1, line = 1 } },
  })
  note.contents = { "# Fresh H1" }
  local out = resolvers.default_note_preview { scope = "lsp.completion", note = note }
  eq(true, out:find("**title:** Fresh H1", 1, true) ~= nil)
  note.contents = { "No heading" }
  rawset(note, "__document", nil)
  out = resolvers.default_note_preview { scope = "lsp.completion", note = note }
  eq(nil, out:find("**title:**", 1, true))
end

T["default_note_preview"]["prefers lazily loaded contents to cached headings"] = function()
  local path = vim.fn.tempname()
  vim.fn.writefile({ "# Current H1" }, path)
  local note = Note.from_cache(path, { headings = { { header = "Old H1", level = 1, line = 1 } } })
  eq({ "# Current H1" }, note.contents)
  local out = resolvers.default_note_preview { scope = "lsp.completion", note = note }
  eq(true, out:find("**title:** Current H1", 1, true) ~= nil)
  vim.uv.fs_unlink(path)
end

T["default_note_preview"]["skips frontmatter when contents were not parsed"] = function()
  local note = raw_note { "---", "# a yaml comment", "title: x", "---", "", "# Real Title" }
  note.metadata = { title = "x" }
  -- The metadata title wins outright.
  local out = resolvers.default_note_preview { scope = "lsp.completion", note = note }
  eq(true, out:find("**title:** x", 1, true) ~= nil)

  -- Without metadata, the yaml comment must not be picked up as the H1.
  note.metadata = {}
  out = resolvers.default_note_preview { scope = "lsp.completion", note = note }
  eq(true, out:find("**title:** Real Title", 1, true) ~= nil)
end

T["default_note_preview"]["uses canonical parsing for loaded contents"] = function()
  local note = raw_note {
    "---",
    "# a yaml comment",
    "---",
    "~~~~markdown",
    "# Tilde-fenced Heading",
    "~~~~",
    "````markdown",
    "# Long-fenced Heading",
    "````",
    "    # Indented Code Heading",
    "%%",
    "# Commented Heading",
    "%%",
    "Real Heading",
    "============",
    "# Later Heading",
  }
  local out = resolvers.default_note_preview { scope = "lsp.completion", note = note }
  eq(true, out:find("**title:** Real Heading", 1, true) ~= nil)
end

T["resolve_item"] = new_set()

T["resolve_item"]["passes items without a registered context through unchanged"] = function()
  local items = {
    { label = "[[foo]]" },
    { label = "[[foo]]", data = 42 },
    { label = "[[foo]]", data = { obsidian_note_preview = 424242 } },
  }
  for _, item in ipairs(items) do
    local result
    docs.resolve_item(item, function(resolved)
      result = resolved
    end)
    eq(item, result)
    eq(nil, result.documentation)
  end
end

T["resolve_item"]["supplies the full semantic title only when resolving"] = function()
  local original_resolve = resolvers.resolve
  local seen
  resolvers.resolve = function(_, ctx, done)
    seen = ctx
    done(resolvers.default_note_preview(ctx))
  end
  local note = raw_note { "# Fallback H1" }
  local item = { label = "test", data = docs.register { note = note } }
  local title = string.rep("界", 100)
  note.metadata.title = title
  local ok, err = xpcall(function()
    local result
    docs.resolve_item(item, function(resolved)
      result = resolved
    end)
    eq("lsp.completion", seen.scope)
    eq(title, seen.title)
    local rendered = result.documentation.value:match "%*%*title:%*%* ([^\n]*)"
    eq(80, vim.fn.strchars(rendered))
    eq(true, vim.endswith(rendered, "…"))
  end, debug.traceback)
  resolvers.resolve = original_resolve
  if not ok then
    error(err, 0)
  end
end

T["resolve_item"]["supplies cached H1 and nil for a missing title without reading disk"] = function()
  local original_resolve = resolvers.resolve
  local seen = {}
  resolvers.resolve = function(_, ctx, done)
    seen[#seen + 1] = { title = ctx.title or false, scope = ctx.scope }
    done "custom"
  end
  local cached_title = string.rep("界", 100)
  local named = Note.from_cache("/nonexistent/cached.md", {
    headings = { { header = cached_title, level = 1, line = 1 } },
  })
  local untitled = Note.from_cache("/nonexistent/untitled.md", {})
  local ok, err = xpcall(function()
    for _, note in ipairs { named, untitled } do
      docs.resolve_item({ label = "item", data = docs.register { note = note } }, function() end)
      eq(nil, rawget(note, "__contents"))
    end
    eq({ { title = cached_title, scope = "lsp.completion" }, { title = false, scope = "lsp.completion" } }, seen)
  end, debug.traceback)
  resolvers.resolve = original_resolve
  if not ok then
    error(err, 0)
  end
end

T["resolve_item"]["keeps live responses and clears oversized history"] = function()
  local original_resolve = resolvers.resolve
  resolvers.resolve = function(_, ctx, done)
    done(ctx.note.id)
  end
  local note = raw_note {}

  local ok, err = xpcall(function()
    local function resolve(item)
      local result
      docs.resolve_item(item, function(resolved)
        result = resolved
      end)
      return result
    end

    docs.begin_request()
    local previous = { label = "previous", data = docs.register { note = note } }

    docs.begin_request()
    local live = {}
    for i = 1, 4097 do
      live[i] = { label = tostring(i), data = docs.register { note = note } }
    end
    for i, item in ipairs(live) do
      local documentation = resolve(item).documentation
      assert(documentation and documentation.value == "foo", "lost live item " .. i)
    end

    docs.begin_request()
    eq(nil, resolve({ label = "previous", data = previous.data }).documentation)
    eq(nil, resolve({ label = "live", data = live[1].data }).documentation)
    local current = { label = "current", data = docs.register { note = note } }
    eq("foo", resolve(current).documentation.value)
  end, debug.traceback)

  resolvers.resolve = original_resolve
  if not ok then
    error(err, 0)
  end
end

return T
