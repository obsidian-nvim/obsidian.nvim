local new_set, eq = MiniTest.new_set, MiniTest.expect.equality

local Path = require "obsidian.path"
local helpers = require "tests.helpers"

local dir
local T = new_set {
  hooks = {
    pre_case = function()
      dir = Path.temp { suffix = "-obsidian-cache" }
      dir:mkdir { parents = true }
      dir = dir:resolve { strict = true }
      require("obsidian").setup { legacy_commands = false, workspaces = { { path = dir } }, cache = { enabled = false } }
    end,
    post_case = function()
      pcall(function()
        require("obsidian.cache").shutdown()
      end)
      vim.fn.delete(tostring(dir), "rf")
      Obsidian = nil
      require("obsidian.lsp.watchfiles").reset_handlers()
    end,
  },
}

T["cache backends"] = new_set()
T["json backend"] = new_set()

T["json backend"]["persists schema v2 entries"] = function()
  local path = tostring(dir / "index.json")
  local vault = vim.fs.normalize(tostring(dir / "vault"))
  local backend_module = require "obsidian.cache.json_backend"
  local backend = backend_module.open { path = path, vault = vault }
  local note_path = vim.fs.joinpath(vault, "Note.md")
  backend:put(note_path, {
    kind = "note",
    stat = { mtime_sec = 1, mtime_nsec = 2, size = 3 },
  })
  backend:flush()

  local decoded = vim.json.decode(table.concat(vim.fn.readfile(path), "\n"))
  eq(2, decoded.schema_version)
  eq(6, decoded.indexer_version)
  eq(vault, decoded.vault)
  eq("note", decoded.entries[note_path].kind)
  eq(nil, decoded.notes)

  local reopened = backend_module.open { path = path, vault = vault }
  eq("note", reopened:get(note_path).kind)
end

T["json backend"]["rebuilds incompatible cache envelopes"] = function()
  local path = tostring(dir / "index.json")
  local vault = vim.fs.normalize(tostring(dir / "vault"))
  vim.fn.writefile({
    vim.json.encode {
      version = 1,
      vault = vault,
      notes = {
        [vim.fs.joinpath(vault, "Stale.md")] = { tags = { "stale" } },
      },
    },
  }, path)

  local backend = require("obsidian.cache.json_backend").open { path = path, vault = vault }
  eq({}, backend:all())
  backend:flush()

  local decoded = vim.json.decode(table.concat(vim.fn.readfile(path), "\n"))
  eq(2, decoded.schema_version)
  eq(6, decoded.indexer_version)
  eq(nil, decoded.version)
  eq(nil, decoded.notes)
end

T["cache backends"]["uses a registered backend by name"] = function()
  helpers.write("# Note", dir / "Note.md")

  local opened = false
  local store = { data = {} }
  function store:get(key)
    return self.data[key]
  end
  function store:all()
    return self.data
  end
  function store:put(key, row)
    self.data[key] = row
  end
  function store:delete(key)
    self.data[key] = nil
  end
  function store:flush() end
  function store:close() end

  local cache = require "obsidian.cache"
  cache.register("custom-test", {
    open = function(opts)
      local vault = vim.fs.normalize(tostring(dir))
      local expected_root = vim.fs.joinpath(vim.fn.stdpath "cache", "obsidian.nvim", vim.fn.sha256(vault):sub(1, 16))
      local expected_path = vim.fs.joinpath(expected_root, "index.json")
      opened = opts.vault == vault and opts.root == expected_root and opts.path == expected_path
      return store
    end,
  })

  cache.setup { enabled = true, backend = "custom-test" }
  vim.wait(1000, function()
    return cache.is_ready()
  end)

  eq(true, opened)
  eq(1, cache.notes.count())
end

T["cache backends"]["binds the store to the selected root, not the visible note"] = function()
  local workspace = require "obsidian.workspace"
  local cache = require "obsidian.cache"
  local parent = workspace.current()
  local nested = dir / "nested"
  nested:mkdir()
  helpers.write("# Outer", dir / "Outer.md")
  helpers.write("# Inner", nested / "Inner.md")
  local child = workspace.new {
    path = nested,
    strict = true,
    overrides = { cache = { enabled = true, backend = "memory" } },
  }
  workspace.list()[#workspace.list() + 1] = child
  parent.overrides = child.overrides

  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_name(buf, tostring(dir / "Outer.md"))
  vim.api.nvim_buf_call(buf, function()
    vim.b.obsidian_buffer = true
    workspace.set(parent)
    -- Switch again before the parent's scheduled scan runs.
    workspace.set(child)
    eq(tostring(child.root), workspace.dir())
    local source = workspace.dir(vim.api.nvim_buf_get_name(buf))
    eq(tostring(parent.root), source)
    eq(false, require("obsidian.picker.references").find_files { dir = source })
    eq(true, cache.is_enabled(nested))
    helpers.wait(cache.is_ready)
    eq(1, cache.notes.count())
    eq(nil, cache.notes.find(tostring(dir / "Outer.md")))
    eq("Inner", cache.notes.get(tostring(nested / "Inner.md")).headings[1].header)

    workspace.set(parent)
    -- A strict nested workspace isn't a subdirectory query on the parent store.
    eq(false, require("obsidian.picker.references").find_files { dir = nested })
  end)
  vim.api.nvim_buf_delete(buf, { force = true })
end

T["cache backends"]["accepts paths through an equivalent symlink"] = function()
  if vim.fn.has "win32" == 1 then
    return
  end

  local workspace = require "obsidian.workspace"
  local real = dir / "real"
  local alias = dir / "alias"
  real:mkdir()
  assert(vim.uv.fs_symlink(tostring(real), tostring(alias), { dir = true }))
  helpers.write("# Note", real / "Note.md")

  local child = assert(workspace.new {
    path = alias,
    strict = true,
    overrides = { cache = { enabled = true, backend = "memory" } },
  })
  workspace.list()[#workspace.list() + 1] = child
  workspace.set(child)

  local cache = require "obsidian.cache"
  helpers.wait(cache.is_ready)
  eq(true, cache.is_enabled(alias))
  eq("Note", cache.notes.find(tostring(alias / "Note.md")).headings[1].header)
end

T["cache backends"]["uses file ignore filters"] = function()
  Path.new(dir / "skip"):mkdir()
  helpers.write("# Keep", dir / "Keep.md")
  helpers.write("# Skip", dir / "skip" / "Skip.md")
  Obsidian.opts.file.ignore_filters = { "skip/" }
  require("obsidian.ignore").clear_cache()

  local cache = require "obsidian.cache"
  cache.setup { enabled = true, backend = "memory" }
  vim.wait(1000, function()
    return cache.is_ready()
  end)

  eq(true, cache.notes.find(tostring(dir / "Keep.md")) ~= nil)
  eq(nil, cache.notes.find(tostring(dir / "skip" / "Skip.md")))
end

T["cache backends"]["stores typed compact note rows"] = function()
  local note_path = tostring(dir / "Note.md")
  helpers.write("---\nid: custom-note\ntags: [Foo]\n---\n# Note\n#Inline", note_path)

  local cache = require "obsidian.cache"
  cache.setup { enabled = true, backend = "memory" }
  vim.wait(1000, function()
    return cache.is_ready()
  end)

  local row = cache.notes.find(note_path)
  eq({ "foo", "inline" }, row.tags)
  eq("note", row.kind)
  eq("number", type(row.stat.mtime_nsec))
  eq("number", type(row.stat.mtime_sec))
  eq("number", type(row.stat.size))
  eq(nil, row.path)
  eq(nil, row.rel_path)
  eq(nil, row.basename)
  eq(nil, row.ext)
  eq(nil, row.folder)
  eq(nil, row.has_frontmatter)
  eq(nil, row.frontmatter_end_line)
  eq("custom-note", row.id)
  eq(nil, row.aliases)
  eq({ id = "custom-note", tags = { "Foo" } }, row.properties)
  eq({ { anchor = "#note", header = "Note", level = 1, line = 5 } }, row.headings)
  eq(nil, row.links_out)
  eq(nil, row.tasks)
end

T["cache backends"]["omits nested frontmatter properties but keeps scalar lists"] = function()
  local note_path = tostring(dir / "Nested.md")
  helpers.write(
    "---\ncustom: value\nlabels: [one, two]\nnested:\n  child: hidden\nempty: {}\nitems:\n  - name: hidden\n---\n# Note",
    note_path
  )

  local row = require("obsidian.cache.note").build(note_path)
  eq({ custom = "value", labels = { "one", "two" } }, row.properties)
end

T["cache backends"]["computes backlink counts from cached links"] = function()
  local note_path = tostring(dir / "A.md")
  helpers.write("# A", note_path)
  helpers.write("---\nproperty: '[[A]]'\n---\n[[A]] [[A|alias]] [A](A.md) [root](/A.md) [[Other]]", dir / "Links.md")

  local cache = require "obsidian.cache"
  cache.setup { enabled = true, backend = "memory" }
  vim.wait(1000, function()
    return cache.is_ready()
  end)

  local note = require("obsidian.note").new("A", {}, {}, note_path)
  note.backlinks_async = function()
    error "backlink search should not run"
  end
  local status
  note:status(true, function(result)
    status = result
  end)

  eq(5, cache.notes.backlink_count(note))
  eq(5, status.backlinks)
end

T["cache backends"]["queries headings with original text and locations"] = function()
  helpers.write("# HTTP API Guide\n\nSubtitle\n--------", dir / "Guide.md")
  helpers.write("# Other", dir / "Other.md")

  local cache = require "obsidian.cache"
  cache.setup { enabled = true, backend = "memory" }
  vim.wait(1000, function()
    return cache.is_ready()
  end)

  eq({
    {
      anchor = "#http-api-guide",
      header = "HTTP API Guide",
      level = 1,
      line = 1,
      path = tostring(dir / "Guide.md"),
    },
  }, cache.notes.find_headings "api")
  eq("Subtitle", cache.notes.find_headings("subtitle")[1].header)
  eq(3, cache.notes.find_headings("subtitle")[1].line)
end

T["cache backends"]["detects same-size edits within one second"] = function()
  local note_path = tostring(dir / "Note.md")
  helpers.write("#one", note_path)

  local store = { data = {} }
  function store:get(key)
    return self.data[key]
  end
  function store:all()
    return self.data
  end
  function store:put(key, row)
    self.data[key] = row
  end
  function store:delete(key)
    self.data[key] = nil
  end
  function store:flush() end
  function store:close() end

  local cache = require "obsidian.cache"
  cache.register("freshness-test", {
    open = function()
      return store
    end,
  })

  cache.setup { enabled = true, backend = "freshness-test" }
  vim.wait(1000, function()
    return cache.is_ready()
  end)
  eq({ "one" }, cache.notes.find(note_path).tags)

  local old_stat = assert(vim.uv.fs_stat(note_path))
  helpers.write("#two", note_path)
  local target_nsec = old_stat.mtime.nsec < 500000000 and 750000000 or 250000000
  assert(vim.uv.fs_utime(note_path, old_stat.atime.sec, old_stat.mtime.sec + target_nsec / 1000000000))
  local new_stat = assert(vim.uv.fs_stat(note_path))
  eq(old_stat.mtime.sec, new_stat.mtime.sec)
  eq(true, old_stat.mtime.nsec ~= new_stat.mtime.nsec)
  eq(old_stat.size, new_stat.size)

  cache.setup { enabled = true, backend = "freshness-test" }
  vim.wait(1000, function()
    return cache.is_ready()
  end)
  eq({ "two" }, cache.notes.find(note_path).tags)
end

T["cache backends"]["hides persisted rows until startup validation finishes"] = function()
  local note_path = tostring(dir / "Note.md")
  helpers.write("#fresh", note_path)

  local stat = assert(vim.uv.fs_stat(note_path))
  local store = {
    data = {
      [vim.fs.normalize(note_path)] = {
        kind = "attachment",
        extension = "md",
        stat = {
          mtime_sec = stat.mtime.sec,
          mtime_nsec = stat.mtime.nsec,
          size = stat.size,
        },
      },
    },
  }
  function store:get(key)
    return self.data[key]
  end
  function store:all()
    return self.data
  end
  function store:put(key, row)
    self.data[key] = row
  end
  function store:delete(key)
    self.data[key] = nil
  end
  function store:flush() end
  function store:close() end

  local cache = require "obsidian.cache"
  cache.register("validation-test", {
    open = function()
      return store
    end,
  })

  cache.setup { enabled = true, backend = "validation-test" }
  eq(nil, cache.notes.find(note_path))
  eq(0, cache.notes.count())

  vim.wait(1000, function()
    return cache.is_ready()
  end)
  eq({ "fresh" }, cache.notes.find(note_path).tags)
end

for _, watch in ipairs { true, false } do
  T["cache backends"]["refreshes once on LSP didSave, file.watch=" .. tostring(watch)] = function()
    Obsidian.opts.file.watch = watch
    local note_path = tostring(dir / "Note.md")
    helpers.write("#one", note_path)

    local cache = require "obsidian.cache"
    cache.setup { enabled = true, backend = "memory" }
    helpers.wait(cache.is_ready, { desc = "initial cache scan" })
    eq({ "one" }, cache.notes.find(note_path).tags)

    local generation = cache.generation()
    helpers.write("#two", note_path)
    require "obsidian.lsp.handlers.did_save" {
      textDocument = { uri = require("obsidian.compat").uri.from_fname(note_path) },
    }

    eq({ "two" }, cache.notes.find(note_path).tags)
    eq(generation + 1, cache.generation())
  end
end

T["cache backends"]["removes stale data when parsing fails"] = function()
  local note_path = tostring(dir / "Note.md")
  helpers.write("#one", note_path)

  local cache = require "obsidian.cache"
  cache.setup { enabled = true, backend = "memory" }
  vim.wait(1000, function()
    return cache.is_ready()
  end)
  eq({ "one" }, cache.notes.find(note_path).tags)

  local Note = require "obsidian.note"
  local from_lines = Note.from_lines
  Note.from_lines = function()
    error "parse failed"
  end
  require("obsidian.lsp.watchfiles").handle {
    { type = "changed", path = note_path },
  }
  Note.from_lines = from_lines

  eq(nil, cache.notes.find(note_path))
end

T["cache backends"]["indexes markdown-like extensions"] = function()
  helpers.write("# Note", dir / "Note.md")
  helpers.write("# Page", dir / "Page.markdown")
  helpers.write("# Query", dir / "Query.qmd")
  helpers.write("# Base", dir / "Base.base")

  local cache = require "obsidian.cache"
  cache.setup { enabled = true, backend = "memory" }
  vim.wait(1000, function()
    return cache.is_ready()
  end)

  eq(4, cache.notes.count())
  eq(true, cache.notes.find(tostring(dir / "Page.markdown")) ~= nil)
  eq(true, cache.notes.find(tostring(dir / "Query.qmd")) ~= nil)
  eq(true, cache.notes.find(tostring(dir / "Base.base")) ~= nil)
end

T["cache backends"]["indexes typed attachment rows separately from notes"] = function()
  local paths = {}
  for _, ext in ipairs(require("obsidian.filetypes").attachment_extensions) do
    local path = dir / ("File." .. ext)
    helpers.write("attachment", path)
    paths[#paths + 1] = tostring(path)
  end
  local note_path = tostring(dir / "Note.md")
  helpers.write("# Note", note_path)

  local cache = require "obsidian.cache"
  cache.setup { enabled = true, backend = "memory" }
  vim.wait(1000, function()
    return cache.is_ready()
  end)

  eq(1, cache.notes.count())
  eq(#paths, cache.attachments.count())
  eq(true, cache.notes.find(note_path) ~= nil)
  eq(nil, cache.attachments.find(note_path))
  for _, path in ipairs(paths) do
    local row = cache.attachments.find(path)
    eq("attachment", row.kind)
    eq(require("obsidian.filetypes").extension(path), row.extension)
    eq("number", type(row.stat.mtime_nsec))
    eq(nil, cache.notes.find(path))
  end
  cache.notes.delete(paths[1])
  eq(true, cache.attachments.find(paths[1]) ~= nil)
end

T["cache backends"]["file watcher registers notes and attachments"] = function()
  local captured
  require "obsidian.lsp.handlers.initialized"(nil, {
    server_request = function(_, registration)
      captured = registration
    end,
  })

  local watched = {}
  for _, watcher in ipairs(captured.registrations[1].registerOptions.watchers) do
    local ext = watcher.globPattern:match "%.([^%.]+)$"
    watched[ext] = true
  end

  for _, ext in ipairs(require("obsidian.filetypes").note_extensions) do
    eq(true, watched[ext])
  end
  for _, ext in ipairs(require("obsidian.filetypes").attachment_extensions) do
    eq(true, watched[ext])
  end
end

T["cache backends"]["excludes vault internals"] = function()
  Path.new(dir / ".obsidian" / "plugins" / "example"):mkdir { parents = true }
  Path.new(dir / ".git"):mkdir()
  helpers.write("# Note", dir / "Note.md")
  helpers.write("image", dir / "Photo.png")
  helpers.write("# Internal", dir / ".obsidian" / "plugins" / "example" / "README.md")
  helpers.write("internal", dir / ".git" / "logo.png")

  local cache = require "obsidian.cache"
  cache.setup { enabled = true, backend = "memory" }
  vim.wait(1000, function()
    return cache.is_ready()
  end)

  eq(1, cache.notes.count())
  eq(1, cache.attachments.count())
  eq(nil, cache.notes.find(tostring(dir / ".obsidian" / "plugins" / "example" / "README.md")))
  eq(nil, cache.attachments.find(tostring(dir / ".git" / "logo.png")))
end

T["cache backends"]["updates typed attachments from watched-file events"] = function()
  local cache = require "obsidian.cache"
  cache.setup { enabled = true, backend = "memory" }
  vim.wait(1000, function()
    return cache.is_ready()
  end)

  local old_path = tostring(dir / "Old.PNG")
  local new_path = tostring(dir / "New.pdf")
  helpers.write("old", old_path)
  require("obsidian.lsp.watchfiles").handle {
    { type = "created", path = old_path },
  }
  eq("png", cache.attachments.get(old_path).extension)
  eq(nil, cache.notes.find(old_path))

  helpers.write("new attachment", new_path)
  vim.fn.delete(old_path)
  require("obsidian.lsp.watchfiles").handle {
    { type = "renamed", old_path = old_path, new_path = new_path },
  }
  eq(nil, cache.attachments.find(old_path))
  eq("pdf", cache.attachments.get(new_path).extension)

  vim.fn.delete(new_path)
  require("obsidian.lsp.watchfiles").handle {
    { type = "deleted", path = new_path },
  }
  eq(nil, cache.attachments.find(new_path))
end

T["cache backends"]["handles raw LSP watched-file events"] = function()
  local cache = require "obsidian.cache"
  cache.setup { enabled = true, backend = "memory" }
  vim.wait(1000, function()
    return cache.is_ready()
  end)

  local note_path = tostring(dir / "Fresh.md")
  helpers.write("# Fresh", note_path)
  require "obsidian.lsp.handlers.did_change_watched_files" {
    changes = {
      {
        uri = require("obsidian.compat").uri.from_fname(note_path),
        type = vim.lsp.protocol.FileChangeType.Created,
      },
    },
  }

  eq(true, cache.notes.find(note_path) ~= nil)
end

T["cache backends"]["rename lifecycle uses store operations only"] = function()
  local old_path = dir / "Old.md"
  local new_path = dir / "New.md"
  helpers.write("# Old", old_path)

  local store = { data = {} }
  function store:get(key)
    return self.data[key]
  end
  function store:all()
    return self.data
  end
  function store:put(key, row)
    self.data[key] = row
  end
  function store:delete(key)
    self.data[key] = nil
  end
  function store:flush() end
  function store:close() end

  local cache = require "obsidian.cache"
  cache.register("rename-test", {
    open = function()
      return store
    end,
  })

  cache.setup { enabled = true, backend = "rename-test" }
  vim.wait(1000, function()
    return cache.is_ready()
  end)

  helpers.write("# New", new_path)
  vim.fn.delete(tostring(old_path))
  require("obsidian.lsp.watchfiles").handle {
    { type = "renamed", old_path = tostring(old_path), new_path = tostring(new_path) },
  }

  eq(nil, cache.notes.find(tostring(old_path)))
  eq(true, cache.notes.find(tostring(new_path)) ~= nil)
end

T["cache backends"]["rename into ignored path removes old entry only"] = function()
  Path.new(dir / "skip"):mkdir()
  local old_path = dir / "Old.md"
  local new_path = dir / "skip" / "New.md"
  helpers.write("# Old", old_path)
  Obsidian.opts.file.ignore_filters = { "skip/" }
  require("obsidian.ignore").clear_cache()

  local cache = require "obsidian.cache"
  cache.setup { enabled = true, backend = "memory" }
  vim.wait(1000, function()
    return cache.is_ready()
  end)

  helpers.write("# New", new_path)
  vim.fn.delete(tostring(old_path))
  require("obsidian.lsp.watchfiles").handle {
    { type = "renamed", old_path = tostring(old_path), new_path = tostring(new_path) },
  }

  eq(nil, cache.notes.find(tostring(old_path)))
  eq(nil, cache.notes.find(tostring(new_path)))
end

T["cache backends"]["rebuild command reparses unchanged file stats"] = function()
  local note_path = tostring(dir / "Note.md")
  helpers.write("#one", note_path)

  local cache = require "obsidian.cache"
  cache.setup { enabled = true, backend = "memory" }
  vim.wait(1000, function()
    return cache.is_ready()
  end)

  eq({ "one" }, cache.notes.get(note_path).tags)
  helpers.write("#two", note_path)

  require "obsidian.commands.rebuild_cache"()
  helpers.wait(function()
    return vim.deep_equal({ "two" }, cache.notes.get(note_path).tags)
  end, { desc = "rebuilt cache to include changed tags" })
end

T["cache backends"]["setup is idempotent and disabled tears down"] = function()
  local puts = 0
  local store = { data = {} }
  function store:get(key)
    return self.data[key]
  end
  function store:all()
    return self.data
  end
  function store:put(key, row)
    puts = puts + 1
    self.data[key] = row
  end
  function store:delete(key)
    self.data[key] = nil
  end
  function store:flush() end
  function store:close() end

  local cache = require "obsidian.cache"
  cache.register("idempotent-test", {
    open = function()
      return store
    end,
  })

  cache.setup { enabled = true, backend = "idempotent-test" }
  cache.setup { enabled = true, backend = "idempotent-test" }
  vim.wait(1000, function()
    return cache.is_ready()
  end)

  local note_path = tostring(dir / "Fresh.md")
  helpers.write("# Fresh", note_path)
  require("obsidian.lsp.watchfiles").handle {
    { type = "created", path = note_path },
  }

  eq(1, puts)

  cache.setup { enabled = false }
  eq(false, cache.is_enabled())
end

T["cache backends"]["filters links, tags, tasks, and headings through document exclusions"] = function()
  local note_path = tostring(dir / "Note.md")
  helpers.write(
    "```\n# Fake\n[[Hidden]] #hidden\n- [ ] hidden task\n```\n"
      .. "%% [[Commented]] #commented %%\n# Real\n[[Shown]] #shown\n- [ ] shown task",
    note_path
  )
  local row = require("obsidian.cache.note").build(note_path)
  eq({ "shown" }, row.tags)
  eq(1, #row.links_out)
  eq("Shown", row.links_out[1].target)
  eq(1, #row.tasks)
  eq("shown task", row.tasks[1].text)
  eq({ { anchor = "#real", header = "Real", level = 1, line = 7 } }, row.headings)
end

return T
