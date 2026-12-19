local h = dofile "tests/helpers.lua"
local T, child = h.child_vault()
local eq = MiniTest.expect.equality

T["uncached links resolve source-relative paths and encoded fragments"] = function()
  h.child_mock_vault_contents(child, {
    ["Projects/Index.md"] = "[local](sub/Present.md) [fragment](Topic%23Section) [[Missing]]",
    ["Projects/sub/Present.md"] = "# Present",
    ["Topic.md"] = "# Section",
  })
  h.child_setup_cache(child, { enabled = false })

  local targets = h.child_await(
    child,
    [=[
    require("obsidian.search.unresolved_index").get(tostring(Obsidian.dir), function(view)
      done(vim.tbl_map(function(entry) return entry.target end, view.unresolved))
    end)
  ]=]
  )
  eq({ "Missing" }, targets)
end

T["uncached index applies ignore rules to disk updates and buffer overlays"] = function()
  h.child_mock_vault_contents(child, {
    [".gitignore"] = "Ignored.md",
    ["Ignored.md"] = "[[Ignored Target]]",
    ["Source.md"] = "[[Visible]]",
  })
  h.child_setup_cache(child, { enabled = false })

  local targets = h.child_await(
    child,
    [=[
    local index = require "obsidian.search.unresolved_index"
    local root = tostring(Obsidian.dir)
    index.get(root, function(view)
      assert(not view.notes[root .. "/Ignored.md"])
      local path = root .. "/Ignored.md"
      require("obsidian.lsp.watchfiles").handle { { type = "changed", path = path } }
      local buf = vim.fn.bufadd(path)
      vim.fn.bufload(buf)
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "[[Ignored Overlay]]" })
      index.get(root, function(updated)
        assert(not updated.notes[path])
        done(vim.tbl_map(function(entry) return entry.target end, updated.unresolved))
      end)
    end)
  ]=]
  )
  eq({ "Visible" }, targets)
end

T["warm index preserves unrelated groups and updates links affected by alias edits and saves"] = function()
  h.child_mock_vault_contents(child, {
    ["Links.md"] = "[[Alias]] [[Unrelated]]",
    ["Note.md"] = "[[Old]]",
  })
  h.child_setup_cache(child, { enabled = false })

  local result = h.child_await(
    child,
    [=[
    local index = require "obsidian.search.unresolved_index"
    local root = tostring(Obsidian.dir)
    local function entries(view)
      local by_target, targets = {}, {}
      for _, entry in ipairs(view.unresolved) do
        by_target[entry.target] = entry
        targets[#targets + 1] = entry.target
      end
      table.sort(targets)
      return targets, by_target.Unrelated
    end
    index.get(root, function(view)
      local before, original = entries(view)
      local path = root .. "/Note.md"
      local buf = vim.fn.bufadd(path)
      vim.fn.bufload(buf)
      local lines = { "---", "aliases: [Alias]", "---", "[[New]]" }
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
      index.get(root, function(modified)
        local overlay, unchanged = entries(modified)
        -- Deliver only didSave, with no watched-file notification.
        vim.fn.writefile(lines, path)
        vim.bo[buf].modified = false
        require("obsidian.lsp.handlers.did_save")({
          textDocument = { uri = require("obsidian.compat").uri.from_fname(path) },
        })
        index.get(root, function(saved)
          done { before = before, overlay = overlay, saved = entries(saved), reused = original == unchanged }
        end)
      end)
    end)
  ]=]
  )

  eq({ "Alias", "Old", "Unrelated" }, result.before)
  eq({ "New", "Unrelated" }, result.overlay)
  eq(result.overlay, result.saved)
  eq(true, result.reused)
end

T["cold uncached parsing yields while notes remain"] = function()
  h.child_mock_vault_contents(child, {
    ["First.md"] = "[[One]]",
    ["Second.md"] = "[[Two]]",
  })
  h.child_setup_cache(child, { enabled = false })

  local result = h.child_await(
    child,
    [=[
    local fs = require "obsidian.fs"
    local read_lines = fs.read_lines
    local started, yielded, yielded_before_next_read
    fs.read_lines = function(path)
      if vim.endswith(tostring(path), ".md") then
        if not started then
          started = true
          vim.schedule(function() yielded = true end)
          -- Deterministically exhaust the first slice's parsing budget.
          vim.uv.sleep(10)
        else
          yielded_before_next_read = yielded == true
        end
      end
      return read_lines(path)
    end
    require("obsidian.search.unresolved_index").get(tostring(Obsidian.dir), function(view)
      fs.read_lines = read_lines
      done { yielded = yielded_before_next_read, count = #view.unresolved }
    end)
  ]=]
  )
  eq(true, result.yielded)
  eq(2, result.count)
end

return T
