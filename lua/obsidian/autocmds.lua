local is_note = require("obsidian.filetypes").is_note
local actions = require "obsidian.actions"
local util = require "obsidian.util"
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

-- Returning from a picker re-enters the same note. Only navigation to a
-- different note should override an explicit workspace selection.
local last_note = {}

local function bufenter_callback(ev)
  local path = vim.api.nvim_buf_get_name(ev.buf)
  local workspace = Workspace.find(path)
  if not workspace or not is_note(path, workspace) then
    return
  end

  if last_note.buf ~= ev.buf or last_note.path ~= path or last_note.workspace ~= workspace then
    last_note = { buf = ev.buf, path = path, workspace = workspace }
    if workspace ~= Workspace.current() then
      Workspace.set(workspace)
    end
  end

  local opts = Workspace.options(workspace)
  if ignore.is_ignored(path, opts) then
    return
  end

  if workspace.name == ".obsidian.wiki" then
    vim.bo[ev.buf].readonly = true
    vim.b[ev.buf].obsidian_help = true
  end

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

local function note_callbacks(buf)
  return Workspace.options(Workspace.find(vim.api.nvim_buf_get_name(buf))).callbacks
end

-- Run enter_note callback.
vim.api.nvim_create_autocmd("User", {
  pattern = "ObsidianNoteEnter",
  callback = function(ev)
    util.fire_callback("enter_note", note_callbacks(ev.buf).enter_note, Note.from_buffer(ev.buf))
  end,
})

-- Run leave_note callback.
vim.api.nvim_create_autocmd("User", {
  pattern = "ObsidianNoteLeave",
  callback = function(ev)
    util.fire_callback("leave_note", note_callbacks(ev.buf).leave_note, Note.from_buffer(ev.buf))
  end,
})

-- Run pre_write_note callback
vim.api.nvim_create_autocmd("User", {
  pattern = "ObsidianNoteWritePre",
  callback = function(ev)
    util.fire_callback("pre_write_note", note_callbacks(ev.buf).pre_write_note, Note.from_buffer(ev.buf))
  end,
})

-- One-shot sync trigger on buffer write.
vim.api.nvim_create_autocmd("User", {
  group = group,
  pattern = "ObsidianNoteWritePost",
  callback = function(ev)
    local fname = vim.api.nvim_buf_get_name(ev.buf or 0)
    local ws = Workspace.find(fname)
    local sync_opts = Workspace.options(ws).sync
    if not ws or not sync_opts.enabled or sync_opts.trigger ~= "on_write" or not is_note(fname, ws) then
      return
    end
    local sync = require "obsidian.sync"
    if not sync.is_configured(ws) then
      return
    end
    sync.sync_once_debounced(ws)
  end,
})
