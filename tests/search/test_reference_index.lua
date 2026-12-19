local h = dofile "tests/helpers.lua"
local T, child = h.child_vault()
local eq = MiniTest.expect.equality

T["file discovery neither parses notes nor waits for unresolved targets"] = function()
  h.child_mock_vault_contents(child, {
    ["Note.md"] = "[[Missing]]",
    ["img.PNG"] = "",
    ["unrelated.txt"] = "",
  })
  h.child_setup_cache(child, { enabled = false })
  local result = h.child_await(
    child,
    [[
    local index = require "obsidian.search.reference_index"
    local root = tostring(Obsidian.dir)
    local search = require "obsidian.search"
    local find, scans = search.find_async, 0
    search.find_async = function(...)
      scans = scans + 1
      return find(...)
    end
    local fs = require "obsidian.fs"
    local read, reads = fs.read_lines, 0
    fs.read_lines = function(path)
      if vim.endswith(tostring(path), ".md") then reads = reads + 1 end
      return read(path)
    end
    index.get(root, { attachments = true }, function(files)
      assert(files.attachments[root .. "/img.PNG"] and not files.attachments[root .. "/unrelated.txt"])
      assert(not files.unresolved and reads == 0)
      index.get(root, { unresolved = "background" }, function(early)
        assert(not early.unresolved and reads == 0)
        index.get(root, { unresolved = true }, function(full)
          done { scans, reads, #full.unresolved }
        end)
      end)
    end)
  ]]
  )
  eq({ 1, 1, 1 }, result)
end

T["cold queries parse matching identifiers only and reuse unchanged rows"] = function()
  h.child_mock_vault_contents(child, {
    ["Note.md"] = "---\naliases: [Friendly]\n---\n[[Missing]]",
    ["Other.md"] = "# Other",
  })
  h.child_setup_cache(child, { enabled = false })
  local result = h.child_await(
    child,
    [[
    local index = require "obsidian.search.reference_index"
    local root = tostring(Obsidian.dir)
    local fs = require "obsidian.fs"
    local read, count = fs.read_lines, 0
    fs.read_lines = function(path, ...)
      if vim.endswith(tostring(path), ".md") then count = count + 1 end
      return read(path, ...)
    end
    local path = root .. "/Note.md"
    index.get(root, { query = "Friendly" }, function(first)
      local row = assert(first.notes[path])
      index.get(root, { query = "Note" }, function(second)
        done { row.aliases[1], row == second.notes[path], row.links_out == nil, count }
      end)
    end)
  ]]
  )
  eq({ "Friendly", true, true, 1 }, result)
end

T["metadata mutations update only affected unresolved groups"] = function()
  h.child_mock_vault_contents(child, { ["Source.md"] = "[[Alias]] [[Other]]", ["Note.md"] = "# Note" })
  h.child_setup_cache(child)
  local result = child.lua [[
    local index = require "obsidian.search.reference_index"
    local root = tostring(Obsidian.dir)
    local function groups()
      local out = {}
      index.get(root, { unresolved = true }, function(view)
        for _, entry in ipairs(view.unresolved) do out[entry.target] = entry end
      end)
      return out
    end
    local before = groups()
    local cache = require "obsidian.cache"
    cache.notes.update(root .. "/Note.md", { aliases = { "Alias" } })
    local after = groups()
    cache.notes.delete(root .. "/Note.md")
    return { before.Alias ~= nil, after.Alias == nil, before.Other == after.Other, groups().Alias ~= nil }
  ]]
  eq({ true, true, true, true }, result)
end

T["attachments and bases require explicit extensions to resolve links"] = function()
  h.child_mock_vault_contents(child, {
    ["Source.md"] = "[[Picture]] [[Picture.png]] [[Plan]] [[Plan.base]] [[Note]] [[Draft]]",
    ["Picture.png"] = "",
    ["Plan.base"] = "",
    ["Note.md"] = "",
    ["Draft.qmd"] = "",
  })
  h.child_setup_cache(child)
  local targets = child.lua [[
    local targets = {}
    require("obsidian.search.reference_index").get(tostring(Obsidian.dir), { unresolved = true }, function(view)
      for _, entry in ipairs(view.unresolved) do targets[#targets + 1] = entry.target end
    end)
    table.sort(targets)
    return targets
  ]]
  eq({ "Picture", "Plan" }, targets)
end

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
    require("obsidian.search.reference_index").get(tostring(Obsidian.dir), { unresolved = true }, function(view)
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
    local index = require "obsidian.search.reference_index"
    local root = tostring(Obsidian.dir)
    index.get(root, { unresolved = true }, function(view)
      assert(not view.notes[root .. "/Ignored.md"])
      local path = root .. "/Ignored.md"
      require("obsidian.lsp.watchfiles").handle { { type = "changed", path = path } }
      local buf = vim.fn.bufadd(path)
      vim.fn.bufload(buf)
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "[[Ignored Overlay]]" })
      index.get(root, { unresolved = true }, function(updated)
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
    local index = require "obsidian.search.reference_index"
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
    index.get(root, { unresolved = true }, function(view)
      local before, original = entries(view)
      local path = root .. "/Note.md"
      local buf = vim.fn.bufadd(path)
      vim.fn.bufload(buf)
      local lines = { "---", "aliases: [Alias]", "---", "[[New]]" }
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
      index.get(root, { unresolved = true }, function(modified)
        local overlay, unchanged = entries(modified)
        -- Deliver only didSave, with no watched-file notification.
        vim.fn.writefile(lines, path)
        vim.bo[buf].modified = false
        require("obsidian.lsp.handlers.did_save")({
          textDocument = { uri = require("obsidian.compat").uri.from_fname(path) },
        })
        index.get(root, { unresolved = true }, function(saved)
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
          -- Exhaust the first slice's parsing budget without sleeping.
          local hrtime = vim.uv.hrtime
          vim.uv.hrtime = function() return hrtime() + 10e6 end
          vim.schedule(function()
            vim.uv.hrtime = hrtime
            yielded = true
          end)
        else
          yielded_before_next_read = yielded == true
        end
      end
      return read_lines(path)
    end
    require("obsidian.search.reference_index").get(tostring(Obsidian.dir), { unresolved = true }, function(view)
      fs.read_lines = read_lines
      done { yielded = yielded_before_next_read, count = #view.unresolved }
    end)
  ]=]
  )
  eq(true, result.yielded)
  eq(2, result.count)
end

return T
