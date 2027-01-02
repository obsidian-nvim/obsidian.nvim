local eq = MiniTest.expect.equality
local h = dofile "tests/helpers.lua"

local T, child = h.child_vault()

T["initialize advertises didRenameFiles file operation support"] = function()
  local filters = child.lua [[
    local filters
    require("obsidian.lsp.handlers.initialize")(vim.empty_dict(), function(_, res)
      filters = res.capabilities.workspace.fileOperations.didRename.filters
    end, { notification = function() end })
    return filters
  ]]

  eq("file", filters[1].scheme)
  eq("**/*.md", filters[1].pattern.glob)
  eq("file", filters[1].pattern.matches)
  eq("file", filters[2].scheme)
  eq("**", filters[2].pattern.glob)
  eq("folder", filters[2].pattern.matches)
end

local function rename(old_name, new_name, choice)
  child.lua("old_name, new_name, choice = ...", { old_name, new_name, choice })
  return h.child_await(
    child,
    [[
      local uri = require("obsidian.compat").uri
      local old_path = tostring(Obsidian.dir / old_name)
      local new_path = tostring(Obsidian.dir / new_name)
      assert(vim.uv.fs_rename(old_path, new_path))
      Obsidian.opts.link.auto_update = choice == nil
      local result = {}
      require("obsidian.api").confirm = function(prompt)
        result.prompt = prompt
        if choice == "No" then
          vim.schedule(function() done(result) end)
        end
        return choice
      end
      require("obsidian.lsp.handlers.did_rename_files")({
        files = { { oldUri = uri.from_fname(old_path), newUri = uri.from_fname(new_path) } },
      }, {
        server_request = function(method, params)
          result.method = method
          result.label = params.label
          result.changes = params.edit.documentChanges
          vim.lsp.util.apply_workspace_edit(params.edit, "utf-8")
          result.lines = vim.api.nvim_buf_get_lines(vim.fn.bufnr(tostring(Obsidian.dir / "ref.md")), 0, -1, false)
          done(result)
        end,
      })
    ]],
    { desc = "rename references" }
  )
end

T["didRenameFiles applies reference edits without file rename"] = function()
  h.child_mock_vault_contents(child, { ["folder/old.md"] = "# Old", ["ref.md"] = "[[old]] [[folder/old]]" })
  local result = rename("folder/old.md", "folder/new.md", "Yes")

  eq("Update 2 reference(s) across 1 file(s) for renamed note 'new'?", result.prompt)
  eq("workspace/applyEdit", result.method)
  eq("Update renamed note references", result.label)
  eq(1, #result.changes)
  eq(2, #result.changes[1].edits)
  eq({ "[[new]] [[folder/new]]" }, result.lines)
end

T["didRenameFiles skips applyEdit when confirmation is declined"] = function()
  h.child_mock_vault_contents(child, { ["old.md"] = "# Old", ["ref.md"] = "[[old]]" })
  local result = rename("old.md", "new.md", "No")

  eq("Update 1 reference(s) across 1 file(s) for renamed note 'new'?", result.prompt)
  eq(nil, result.method)
end

T["didRenameFiles updates references to a renamed note"] = function()
  local root = child.Obsidian.dir
  h.mock_vault_contents(root, { ["old.md"] = "# Old", ["ref.md"] = "[[old]] [Old](old.md)" })
  local result = rename("old.md", "new.md")
  eq({ "[[new]] [Old](new.md)" }, result.lines)
  eq(true, (root / "new.md"):is_file())
  eq(false, (root / "old.md"):exists())
end

T["didRenameFiles updates folder-relative links only"] = function()
  h.child_mock_vault_contents(child, {
    ["old/index.md"] = "# Index",
    ["old/other.md"] = "# Other",
    ["ref.md"] = "[[old/index]] [[index]] [[old/index|old/index]]\n[Other](old/other.md) [Root](/old/index.md) [Dot](./old/index.md)",
  })

  local result = rename("old", "new")
  eq({
    "[[new/index]] [[index]] [[new/index|old/index]]",
    "[Other](new/other.md) [Root](/new/index.md) [Dot](./new/index.md)",
  }, result.lines)
end

local function inventory()
  return h.child_await(
    child,
    [[
    local root = tostring(Obsidian.dir)
    require("obsidian.search.reference_index").get(root, { unresolved = true }, function(view)
      local paths = {}
      for path in pairs(view.notes) do
        paths[#paths + 1] = vim.fs.relpath(root, path)
      end
      table.sort(paths)
      done({ paths, #view.unresolved })
    end)
  ]]
  )
end

for _, cached in ipairs { true, false } do
  T["didRenameFiles refreshes warm indexes without watchers; cache=" .. tostring(cached)] = function()
    child.lua [[Obsidian.opts.file.watch = false]]
    h.child_mock_vault_contents(child, {
      ["old/a.md"] = "a",
      ["old/sub/b.md"] = "b",
      ["ref.md"] = "[[old/a]] [[old/sub/b]]",
    })
    h.child_setup_cache(child, { enabled = cached, backend = "memory" })
    eq({ { "old/a.md", "old/sub/b.md", "ref.md" }, 0 }, inventory())
    local result = rename("old", "new")
    eq({ "[[new/a]] [[new/sub/b]]" }, result.lines)
    eq({ { "new/a.md", "new/sub/b.md", "ref.md" }, 0 }, inventory())
    rename("new/a.md", "new/c.md", "No")
    eq({ { "new/c.md", "new/sub/b.md", "ref.md" }, 1 }, inventory())
  end
end

T["didRenameFiles uses the renamed note's workspace rather than the selected one"] = function()
  h.child_mock_vault_contents(child, { ["nested/old.md"] = "old", ["ref.md"] = "[[nested/old]]" })
  child.lua [[
    local root = tostring(Obsidian.dir)
    require("obsidian.workspace").setup {
      { name = "vault", path = root },
      { name = "nested", path = root .. "/nested", overrides = { link = { auto_update = true } } },
    }
  ]]
  local result = rename("nested/old.md", "nested/new.md", "No")
  eq(nil, result.prompt)
  eq({ "[[nested/new]]" }, result.lines)
end

T["didRenameFiles skips confirmation when auto_update is enabled"] = function()
  h.child_mock_vault_contents(child, { ["old.md"] = "# Old", ["ref.md"] = "[[old]]" })
  local result = rename("old.md", "new.md")

  eq(nil, result.prompt)
  eq("workspace/applyEdit", result.method)
  eq({ "[[new]]" }, result.lines)
end

return T
