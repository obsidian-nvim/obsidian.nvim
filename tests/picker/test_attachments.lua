local h = dofile "tests/helpers.lua"
local T, child = h.child_vault()
local eq = MiniTest.expect.equality

for _, cached in ipairs { false, true } do
  T["attachments lists only existing vault attachments, cache=" .. tostring(cached)] = function()
    h.child_mock_vault_contents(child, {
      ["Note.md"] = "![[Missing.pdf]]",
      ["Slides.PNG"] = "image",
      ["docs/Slides.pdf"] = "pdf",
      ["skip.txt"] = "",
      [".obsidian/private.png"] = "",
      [".gitignore"] = "ignored.jpg",
      ["ignored.jpg"] = "",
    })
    h.child_setup_cache(child, { enabled = cached, backend = "memory" })
    local result = h.child_await(
      child,
      [[
      Obsidian.opts.search.sort_by = "path"
      Obsidian.opts.search.sort_reversed = false
      local fs = require "obsidian.fs"
      local read, note_reads = fs.read_lines, 0
      fs.read_lines = function(path, ...)
        if vim.endswith(tostring(path), ".md") then note_reads = note_reads + 1 end
        return read(path, ...)
      end
      local opened = {}
      vim.ui.open = function(path) opened[#opened + 1] = path end
      Obsidian.picker.select = function(entries, opts, choose)
        assert(opts.prompt == "Attachments" and opts.allow_multiple)
        local labels = {}
        for _, entry in ipairs(entries) do
          assert(entry.user_data.attachment and not entry.user_data.missing)
          labels[#labels + 1] = entry.text
        end
        local preview = opts.preview_item(entries[1])
        local lines = vim.api.nvim_buf_get_lines(preview.buf, 0, -1, false)
        choose(entries)
        done { labels = labels, opened = opened, preview = lines, note_reads = note_reads }
      end
      vim.cmd "Obsidian attachments"
    ]]
    )
    eq({ "docs/Slides.pdf", "Slides.PNG" }, result.labels)
    eq({ tostring(child.Obsidian.dir / "docs/Slides.pdf"), tostring(child.Obsidian.dir / "Slides.PNG") }, result.opened)
    eq({ "pdf" }, result.preview)
    eq(0, result.note_reads)
  end
end

T["attachments filters relative paths once and keeps Quick Switch results separate"] = function()
  h.child_mock_vault_contents(child, {
    ["Project Files/[1].png"] = "",
    ["Project Files/1.png"] = "",
    ["Other/[1].png"] = "",
    ["Note.md"] = "",
  })
  h.child_setup_cache(child)
  local result = child.lua [[
    local labels = {}
    vim.ui.open = function() error("cancelled selection opened a file") end
    Obsidian.picker.select = function(entries, opts, choose)
      assert(not opts.query)
      labels[#labels + 1] = vim.tbl_map(function(entry) return entry.text end, entries)
      choose({})
    end
    Obsidian.opts.quick_switch.show_attachments = true
    vim.cmd "Obsidian quick_switch"
    vim.cmd "Obsidian attachments PROJECT files/[1]"
    vim.cmd "Obsidian attachments"
    vim.cmd "Obsidian quick_switch"
    return labels
  ]]
  eq(4, #result[1])
  eq({ "Project Files/[1].png" }, result[2])
  eq(3, #result[3])
  eq(4, #result[4])
end

T["find_files toggles existing notes, attachments and unresolved links independently"] = function()
  h.child_mock_vault_contents(child, {
    ["Note.md"] = "[[Missing]] ![[Missing.pdf]]",
    ["Image.png"] = "",
  })
  h.child_setup_cache(child)
  local result = child.lua [[
    local picker = Obsidian.picker
    local function labels(opts)
      local values
      picker.select = function(entries)
        values = vim.tbl_map(function(entry) return entry.text end, entries)
        table.sort(values)
      end
      picker.find_files(opts)
      return values
    end
    return {
      missing = labels { show_notes = false, show_unresolved = true },
      with_notes = labels { show_unresolved = true },
      with_files = labels { show_notes = false, show_attachments = true, show_unresolved = true },
      existing = labels { show_attachments = true, show_unresolved = false },
    }
  ]]
  eq({ "Missing", "Missing.pdf" }, result.missing)
  eq({ "Missing", "Missing.pdf", "Note" }, result.with_notes)
  eq({ "Image.png", "Missing", "Missing.pdf" }, result.with_files)
  eq({ "Image.png", "Note" }, result.existing)
end

T["disabling every kind does not fall back to a filesystem search"] = function()
  h.child_setup_cache(child, { enabled = false })
  local count = child.lua [[
    local count
    require("obsidian.search").find_async = function() error("unexpected scan") end
    Obsidian.picker.find_files {
      show_notes = false,
      callback = function(paths) count = #paths end,
    }
    return count
  ]]
  eq(0, count)
end

T["attachments reports an empty result without opening a picker"] = function()
  h.child_mock_vault_contents(child, { ["Image.png"] = "" })
  h.child_setup_cache(child)
  local message = child.lua [[
    local message
    require("obsidian.log").info = function(msg) message = msg end
    Obsidian.picker.select = function() error("unexpected empty picker") end
    vim.cmd "Obsidian attachments pdf"
    return message
  ]]
  eq("No matching attachments", message)
end

return T
