local api = require "obsidian.api"
local is_note = require("obsidian.filetypes").is_note
local actions = require "obsidian.actions"
local util = require "obsidian.util"
local Path = require "obsidian.path"
local Note = require "obsidian.note"
local ignore = require "obsidian.ignore"
local Workspace = require "obsidian.workspace"
local group = vim.api.nvim_create_augroup("obsidian_setup", { clear = true })

-- wrapper for creating autocmd events
---@param pattern string
local function exec_autocmds(pattern)
  vim.api.nvim_exec_autocmds("User", { pattern = pattern })
end

local function create_autocmd(events, buffer, callback)
  vim.api.nvim_create_autocmd(events, {
    group = group,
    buffer = buffer,
    callback = callback,
  })
end

-- Complete setup and update workspace (if needed) when entering a markdown buffer.
local function bufenter_callback(ev)
  -- Set the current directory of the buffer.
  local buf_dir = vim.fs.dirname(ev.file)
  if buf_dir then
    Obsidian.buf_dir = Path.new(buf_dir)
  end

  -- Check if we're in *any* workspace.
  local workspace = api.find_workspace(ev.file)
  if not workspace or not is_note(ev.file, workspace) then
    return
  end

  if workspace ~= Obsidian.workspace then
    Workspace.set(workspace)
  end

  -- Check if this file should be ignored based on this workspace's file.ignore_filters.
  if ignore.is_ignored(ev.file) then
    return
  end

  if workspace.name == ".obsidian.wiki" then
    vim.bo[ev.buf].readonly = true
    vim.b[ev.buf].obsidian_help = true
  end

  local opts = Obsidian.opts

  vim.b[ev.buf].obsidian_buffer = true
  vim.bo[ev.buf].includeexpr = "v:lua.require('obsidian.link').includeexpr(v:fname)"

  if opts.comment.enabled then
    vim.o.commentstring = "%%%s%%"
  end

  -- Register keymap.
  if vim.g.obsidian_default_keymap ~= false then -- NOTE: not in config since not sure whether the confusion and the small interface is worth it, might remove in major release
    vim.keymap.set("n", "<CR>", actions.smart_action, { expr = true, buffer = true, desc = "Obsidian Smart Action" })
    vim.keymap.set("n", "<C-a>", actions.increment, { expr = true, buffer = true, desc = "Obsidian Increment" })
    vim.keymap.set("n", "<C-x>", actions.decrement, { expr = true, buffer = true, desc = "Obsidian Decrement" })

    vim.keymap.set("n", "]o", function()
      actions.nav_link("next", true)
    end, { buffer = true, desc = "Obsidian Next Link" })

    vim.keymap.set("n", "[o", function()
      actions.nav_link("prev", true)
    end, { buffer = true, desc = "Obsidian Previous Link" })
  end

  require("obsidian.lsp").start(ev.buf)
  require("obsidian.embed").attach(ev.buf)

  if opts.footer.enabled then
    require("obsidian.footer").start(ev.buf)
  end

  exec_autocmds "ObsidianNoteEnter"
end

-- Window-local fold options must be set for each window that displays a note.
-- Remember the first setup per window and buffer so later user overrides persist.
local function setup_folding()
  local bufnr = vim.api.nvim_get_current_buf()
  if not vim.b[bufnr].obsidian_buffer then
    return
  end
  local workspace = api.find_workspace(vim.api.nvim_buf_get_name(bufnr))
  if not workspace or not api._workspace_opts(workspace).folding.enabled then
    return
  end
  local seen = vim.w.obsidian_folding_attached or {}
  local key = tostring(bufnr)
  if not seen[key] then
    require("obsidian.folding")._enable()
    seen[key] = true
    vim.w.obsidian_folding_attached = seen
  end
end

vim.api.nvim_create_autocmd({ "BufWinEnter", "WinEnter" }, {
  group = group,
  callback = setup_folding,
})

vim.api.nvim_create_autocmd("BufWipeout", {
  group = group,
  callback = function(ev)
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      local seen = vim.w[win].obsidian_folding_attached
      if seen and seen[tostring(ev.buf)] then
        seen[tostring(ev.buf)] = nil
        vim.w[win].obsidian_folding_attached = seen
      end
    end
  end,
})

vim.api.nvim_create_autocmd("FileType", {
  group = group,
  pattern = { "markdown", "quarto" },
  callback = function(args)
    create_autocmd("BufEnter", args.buf, bufenter_callback)
    create_autocmd("BufLeave", args.buf, function(ev)
      if not vim.b[ev.buf].obsidian_buffer then
        return
      end
      exec_autocmds "ObsidianNoteLeave"
    end)
    create_autocmd({ "InsertLeave", "TextChanged" }, args.buf, function(ev)
      if not vim.b[ev.buf].obsidian_buffer then
        return
      end
      if ev.event == "InsertLeave" then
        require("obsidian.inlay_hints.completion").observe(ev.buf)
      end
      require("obsidian.inlay_hints").schedule_refresh(ev.buf)
    end)
    create_autocmd("CursorMovedI", args.buf, function(ev)
      if not vim.b[ev.buf].obsidian_buffer then
        return
      end
      local _, left_completion = require("obsidian.inlay_hints.completion").observe(ev.buf)
      if left_completion then
        require("obsidian.inlay_hints").schedule_refresh(ev.buf, { allow_insert = true })
      end
    end)
    create_autocmd("BufWritePre", args.buf, function(ev)
      if not vim.b[ev.buf].obsidian_buffer then
        return
      end

      exec_autocmds "ObsidianNoteWritePre"
      local note = Note.from_buffer(ev.buf)
      if not vim.b[ev.buf].obsidian_help then
        pcall(function()
          vim.cmd "undojoin"
        end)
        note:update_frontmatter(ev.buf) -- Update buffer with new frontmatter.
        pcall(function()
          vim.cmd "undojoin"
        end)
      end
    end)
    create_autocmd("BufWritePost", args.buf, function(ev)
      if not vim.b[ev.buf].obsidian_buffer then
        return
      end
      exec_autocmds "ObsidianNoteWritePost"
    end)
  end,
})

-- Run enter_note callback.
vim.api.nvim_create_autocmd("User", {
  pattern = "ObsidianNoteEnter",
  callback = function(ev)
    util.fire_callback("enter_note", Obsidian.opts.callbacks.enter_note, Note.from_buffer(ev.buf))
  end,
})

-- Run leave_note callback.
vim.api.nvim_create_autocmd("User", {
  pattern = "ObsidianNoteLeave",
  callback = function(ev)
    util.fire_callback("leave_note", Obsidian.opts.callbacks.leave_note, Note.from_buffer(ev.buf))
  end,
})

-- Run pre_write_note callback
vim.api.nvim_create_autocmd("User", {
  pattern = "ObsidianNoteWritePre",
  callback = function(ev)
    util.fire_callback("pre_write_note", Obsidian.opts.callbacks.pre_write_note, Note.from_buffer(ev.buf))
  end,
})

-- One-shot sync trigger on buffer write.
vim.api.nvim_create_autocmd("User", {
  group = group,
  pattern = "ObsidianNoteWritePost",
  callback = function(ev)
    local sync_opts = Obsidian.opts.sync
    if not sync_opts or not sync_opts.enabled or sync_opts.trigger ~= "on_write" then
      return
    end
    local fname = vim.api.nvim_buf_get_name(ev.buf or 0)
    local ws = api.find_workspace(fname)
    if not ws or not is_note(fname, ws) then
      return
    end
    local sync = require "obsidian.sync"
    if not sync.is_configured(ws) then
      return
    end
    sync.sync_once_debounced(ws)
  end,
})
