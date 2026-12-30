local eq = MiniTest.expect.equality
local h = dofile "tests/helpers.lua"

local T, child = h.child_vault {
  pre_case = [[
    vim.ui.progress_status()
    events = {}
    vim.api.nvim_create_autocmd("Progress", {
      pattern = "obsidian.nvim",
      callback = function(ev)
        table.insert(events, ev.data)
      end,
    })
    cancel_check = function()
      vim.api.nvim_echo({ { "Stop" } }, false, {
        id = events[1].id, source = "obsidian.nvim", kind = "progress", status = "cancel", title = "Checking vault",
      })
    end
    require("obsidian.log").set_level(vim.log.levels.INFO)
    vim.notify = function(msg, level)
      summary, severity = msg, level
    end
  ]],
}

local function check(status)
  child.cmd "Obsidian check"
  h.child_wait(child, "return summary ~= nil", { desc = "vault check summary" })
  eq(status, child.lua_get "events[#events].status")
  eq("", child.lua_get "vim.ui.progress_status()")
  return child.lua_get "summary"
end

T["scans only vault notes and reports warnings and parser errors"] = function()
  h.child_mock_vault_contents(child, {
    ["no-frontmatter.md"] = "note",
    ["broken.md"] = "note",
    ["templates/t.md"] = "note",
    ["hidden/.a.md"] = "note",
    ["image.jpg"] = "image",
    [".gitignore"] = "ignored.md",
    ["ignored.md"] = "ignored",
  })
  child.lua [[
    local Note = require "obsidian.note"
    local read = Note.get
    Note.get = function(path, opts)
      if vim.fs.basename(path) == "broken.md" then
        error("invalid 100%", 0)
      end
      return read(path, opts)
    end
  ]]
  local summary = check "failed"
  eq(true, vim.startswith(summary, "Checked 2 notes in "))
  eq(true, summary:find("'no-frontmatter.md' missing frontmatter", 1, true) ~= nil)
  eq(true, summary:find("Failed to parse note 'broken.md': invalid 100%", 1, true) ~= nil)
  eq(vim.log.levels.ERROR, child.lua_get "severity")
end

T["checks saved frontmatter even when a draft fixes it"] = function()
  h.write("body", child.Obsidian.dir / "saved.md")
  child.lua [[
    vim.cmd.edit(vim.fn.fnameescape(tostring(Obsidian.dir / "saved.md")))
    vim.api.nvim_buf_set_lines(0, 0, 0, false, { "---", "id: saved", "---" })
  ]]
  eq(true, check("success"):find("'saved.md' missing frontmatter", 1, true) ~= nil)
end

T["check and the note iterator include deeply nested notes"] = function()
  local deep = string.rep("folder/", 12) .. "note.md"
  h.child_mock_vault_contents(child, {
    [deep] = "# Deep",
    ["templates/t.md"] = "template",
    ["config/internal.md"] = "internal",
  })
  child.lua [[Obsidian.opts.sync.config_dir = "config"]]
  local summary = check "success"
  eq(true, summary:find(deep, 1, true) ~= nil)
  eq(nil, summary:find("internal.md", 1, true))
  local paths = child.lua [[
    local found = {}
    for path in require("obsidian.fs").dir() do
      table.insert(found, vim.fs.relpath(tostring(Obsidian.dir), path))
    end
    return found
  ]]
  eq({ deep }, paths)
end

T["empty vault completes without dividing by zero"] = function()
  eq(true, vim.startswith(check "success", "Checked 0 notes in "))
  eq(vim.log.levels.INFO, child.lua_get "severity")
end

T["yields during parsing with a known total and no busy buffers"] = function()
  child.lua [[
    for i = 1, 101 do
      vim.fn.writefile({"note"}, tostring(Obsidian.dir / (i .. ".md")))
    end
    local Note = require "obsidian.note"
    local count = 0
    Note.get = function()
      assert(vim.bo.busy == 0)
      count = count + 1
      if count == 1 then
        vim.schedule(function() first_batch = count end)
      end
      return { has_frontmatter = true }
    end
  ]]
  eq(true, vim.startswith(check "success", "Checked 101 notes in "))
  eq(true, child.lua_get "first_batch < 101")
  eq("running", child.lua_get "events[2].status")
  eq(true, child.lua_get "events[2].percent < 100")
end

T["scheduled discovery failure clears progress"] = function()
  h.write("note", child.Obsidian.dir / "a.md")
  child.lua [[
    require("obsidian.filetypes").kind = function() error("scan failed") end
  ]]
  eq(true, check("failed"):find("scan failed", 1, true) ~= nil)
end

T["native cancellation stops discovery without a stale summary"] = function()
  h.write("note", child.Obsidian.dir / "a.md")
  child.lua [[
    vim.cmd "Obsidian check"
    cancel_check()
    vim.schedule(function() drained = true end)
  ]]
  h.child_wait(child, "return drained", { desc = "cancelled discovery batch" })
  eq(2, child.lua_get "#events")
  eq(true, child.lua_get "summary == nil")
  eq("", child.lua_get "vim.ui.progress_status()")
end

T["cancellation between batches stops parsing"] = function()
  child.lua [[
    for i = 1, 101 do
      vim.fn.writefile({"note"}, tostring(Obsidian.dir / (i .. ".md")))
    end
    count = 0
    require("obsidian.note").get = function()
      count = count + 1
      if count == 1 then
        vim.schedule(function()
          cancel_check()
          at_cancel = count
          vim.defer_fn(function() drained = true end, 1)
        end)
      end
      return { has_frontmatter = true }
    end
    vim.cmd "Obsidian check"
  ]]
  h.child_wait(child, "return drained", { desc = "cancelled parsing batch" })
  eq(true, child.lua_get "count == at_cancel and count < 101")
  eq(true, child.lua_get "summary == nil")
  eq("", child.lua_get "vim.ui.progress_status()")
end

return T
