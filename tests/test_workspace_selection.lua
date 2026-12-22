local eq = MiniTest.expect.equality
local h = dofile "tests/helpers.lua"

local T, child = h.child_vault {
  pre_case = [[
    local a = tostring(Obsidian.dir)
    local b = a .. "-other"
    vim.g.test_vaults = { a, b }
    vim.fn.mkdir(b, "p")
    vim.fn.writefile({ "# Source" }, a .. "/Source.md")
    vim.fn.writefile({ "# Target" }, b .. "/Target.md")
    require("obsidian").setup {
      legacy_commands = false,
      workspaces = {
        { name = "a", path = a, overrides = {
          attachments = { folder = "images" },
          frontmatter = { enabled = false },
          callbacks = { pre_write_note = function() vim.g.written_in = "a" end },
        } },
        { name = "b", path = b, overrides = { frontmatter = { enabled = true } } },
      },
    }
    vim.cmd.edit(a .. "/Source.md")
    assert(vim.b.obsidian_buffer)
    vim.cmd("Obsidian workspace b")
  ]],
  post_case = [[
    for _, path in ipairs(vim.g.test_vaults) do
      vim.fn.delete(path, "rf")
    end
  ]],
}

for _, cached in ipairs { false, true } do
  T["quick switch searches the selected workspace, cache=" .. tostring(cached)] = function()
    if cached then
      h.child_setup_cache(child)
    end
    local files = child.lua [[
      local files
      Obsidian.picker.select = function(items)
        files = vim.tbl_map(function(item)
          return vim.fs.basename(type(item) == "string" and item or item.filename)
        end, items)
      end
      vim.cmd("Obsidian quick_switch")
      assert(vim.wait(2000, function() return files ~= nil end))
      return files
    ]]
    eq({ "Target.md" }, files)
  end
end

T["search uses the selection while note actions use the source"] = function()
  local dirs = child.lua [[
    local dirs = {}
    local function capture(opts)
      dirs[#dirs + 1] = tostring(opts.dir)
    end
    Obsidian.picker.grep = capture
    Obsidian.picker.find_files = capture
    vim.cmd("Obsidian search needle")
    local actions = require "obsidian.actions"
    actions.insert_link()
    actions.merge_note()
    actions.link { start = { line = 0, character = 2 }, ["end"] = { line = 0, character = 8 } }
    return dirs
  ]]
  local a, b = unpack(child.g.test_vaults)
  eq({ b, a, a, a }, dirs)
end

T["embeds resolve in the source workspace even when the selected vault has a match"] = function()
  child.lua [=[
    local a = vim.g.test_vaults[1]
    vim.fn.mkdir(a .. "/notes")
    vim.fn.writefile({ "source body" }, a .. "/notes/Target.md")
    vim.api.nvim_set_current_line("![[Target]]")
    local buf = vim.api.nvim_get_current_buf()
    require("obsidian.embed").refresh(buf)
  ]=]
  local marks =
    [[vim.api.nvim_buf_get_extmarks(0, vim.api.nvim_create_namespace("obsidian-nvim-embeds"), 0, -1, { details = true })]]
  h.child_wait(child, "return #" .. marks .. " > 0", { desc = "embed preview" })
  eq("source body", child.lua("return " .. marks .. "[1][4].virt_lines[1][2][1]"))
end

T["writing and attaching to the open note use its own overrides"] = function()
  local result = child.lua [[
    local path = require("obsidian.attachment").destination_path("test.png", 0)
    vim.cmd.write()
    return { path, vim.fn.getline(1), vim.g.written_in, Obsidian.workspace.name }
  ]]
  eq({ child.g.test_vaults[1] .. "/images/test.png", "# Source", "a", "b" }, result)
end

T["on-write sync uses the source workspace and its backend"] = function()
  local synced = child.lua [[
    local synced
    require("obsidian.sync").register("source", {
      is_configured = function() return true end,
      sync_once = function(dir) synced = dir end,
    })
    Obsidian.workspaces[1].overrides.sync = { enabled = true, backend = "source", trigger = "on_write" }
    vim.g.obsidian_sync_on_write_debounce_ms = 1
    vim.cmd.write()
    assert(vim.wait(1000, function() return synced ~= nil end))
    return synced
  ]]
  eq(child.g.test_vaults[1], synced)
end

T["returning from a picker preserves selection until a different note is entered"] = function()
  local changes = child.lua [[
    local a, b = unpack(vim.g.test_vaults)
    local changes = {}
    vim.api.nvim_create_autocmd("User", {
      pattern = "ObsidianWorkspaceSet",
      callback = function(ev) changes[#changes + 1] = ev.data.workspace.name end,
    })
    local scratch = vim.api.nvim_create_buf(false, true)
    local win = vim.api.nvim_open_win(scratch, true, { relative = "editor", row = 0, col = 0, width = 20, height = 2 })
    vim.api.nvim_win_close(win, true)
    assert(Obsidian.workspace.name == "b")
    vim.cmd.edit(b .. "/Target.md")
    vim.cmd.edit(a .. "/Source.md")
    return changes
  ]]
  eq({ "a" }, changes)
end

return T
