local h = dofile "tests/helpers.lua"
local T, child = h.child_vault()
local eq = MiniTest.expect.equality

T["yields during indexing and reconciles rows only after the walk"] = function()
  h.child_mock_vault_contents(child, {
    [".git/index.md"] = "# Internal",
    [".custom/plugins/README.md"] = "# Internal",
    [".hidden/Keep.md"] = "# Keep",
    [".gitignore"] = "Gitignored.md",
    ["Gitignored.md"] = "# Keep",
  })

  local result = h.child_await(
    child,
    [[
    local cache = require "obsidian.cache"
    local fs = require "obsidian.fs"
    local note = require "obsidian.cache.note"
    local watchfiles = require "obsidian.lsp.watchfiles"
    local vault = tostring(Obsidian.dir)
    Obsidian.opts.sync.config_dir = ".custom"
    for i = 1, 130 do
      vim.fn.writefile({ "# Note" }, vim.fs.joinpath(vault, i .. ".md"))
    end

    local stale, late = vim.fs.joinpath(vault, "Stale.md"), vim.fs.joinpath(vault, "Late.md")
    local store = require("obsidian.cache.memory_backend").open({ vault = vault })
    store:put(stale, { kind = "note" })
    store:put(late, { kind = "note" })
    cache.register_backend("scan-test", { open = function() return store end })

    local build = note.build
    local builds, builds_at_yield, visible_at_yield = 0, nil, nil
    note.build = function(...)
      builds = builds + 1
      if builds == 1 then
        vim.defer_fn(function()
          builds_at_yield = builds
          visible_at_yield = cache.is_ready() or cache.notes.count() > 0
        end, 0)
      end
      return build(...)
    end

    local walk = fs.walk_async
    fs.walk_async = function(root, opts, visit, on_done)
      return walk(root, opts, visit, function()
        -- The persisted row wasn't found by the walker, but a new file with
        -- that path arrived before the sweep. Its new row must survive.
        vim.fn.writefile({ "#late" }, late)
        watchfiles.handle({ { type = "created", path = late } })
        on_done()
      end)
    end

    local scandir = vim.uv.fs_scandir
    local walked_internals = false
    vim.uv.fs_scandir = function(path, ...)
      if path == vim.fs.joinpath(vault, ".git") or path == vim.fs.joinpath(vault, ".custom") then
        walked_internals = true
      end
      return scandir(path, ...)
    end

    cache.setup({ enabled = true, backend = "scan-test" })
    cache.when_ready(function()
      vim.uv.fs_scandir = scandir
      note.build = build
      fs.walk_async = walk
      done({
        yielded = builds_at_yield ~= nil and builds_at_yield > 0 and builds_at_yield < builds,
        visible_at_yield = visible_at_yield,
        walked_internals = walked_internals,
        count = cache.notes.count(),
        stale_removed = store:get(stale) == nil,
        late_tags = cache.notes.get(late).tags,
      })
    end)
  ]],
    { desc = "batched startup indexing" }
  )

  eq({
    yielded = true,
    visible_at_yield = false,
    walked_internals = false,
    count = 133,
    stale_removed = true,
    late_tags = { "late" },
  }, result)
end

T["switching vaults cancels an in-progress scan"] = function()
  local result = h.child_await(
    child,
    [[
    local cache = require "obsidian.cache"
    local note = require "obsidian.cache.note"
    local vault = tostring(Obsidian.dir)
    local new_vault = require("obsidian.path").temp({ suffix = "-next-vault" })
    new_vault:mkdir({ parents = true })
    for i = 1, 130 do
      vim.fn.writefile({ "# Old" }, vim.fs.joinpath(vault, i .. ".md"))
    end
    local new_note = tostring(new_vault / "New.md")
    vim.fn.writefile({ "# New" }, new_note)

    local opts = { enabled = true, backend = "memory" }
    local old_ready, old_built_after_switch, switch_queued, switched = false, false, false, false
    local build = note.build
    note.build = function(path, ...)
      if vim.startswith(path, vault .. "/") then
        if switched then
          old_built_after_switch = true
        elseif not switch_queued then
          switch_queued = true
          vim.defer_fn(function()
            switched = true
            Obsidian.dir = new_vault
            cache.setup(opts)
            cache.when_ready(function()
              note.build = build
              done({
                old_ready = old_ready,
                old_built_after_switch = old_built_after_switch,
                count = cache.notes.count(),
                has_new_note = cache.notes.find(new_note) ~= nil,
              })
              vim.fn.delete(vault, "rf")
            end)
          end, 0)
        end
      end
      return build(path, ...)
    end

    cache.setup(opts)
    cache.when_ready(function() old_ready = true end)
  ]],
    { desc = "cache ready after switching vault during startup" }
  )

  eq({ old_ready = false, old_built_after_switch = false, count = 1, has_new_note = true }, result)
end

return T
