local log = require "obsidian.log"
local legacycommands = require "obsidian.commands.init-legacy"
local picker = require "obsidian.picker"

---@alias obsidian.CommandsModule obsidian.commands.Module
---@class obsidian.commands.Module
---@field commands table<string, obsidian.commands.Config>
local M = { commands = {} }

local function in_note()
  return vim.bo.filetype == "markdown"
end

---@param commands table<string,obsidian.commands.Config>
---@param is_visual boolean
---@param is_note boolean
---@return string[]
local function get_commands_by_context(commands, is_visual, is_note)
  local choices = vim.tbl_values(commands)
  ---@diagnostic disable-next-line: call-non-callable
  return vim
    .iter(choices)
    :filter(function(config)
      if is_visual then
        return config.range ~= nil
      else
        return config.range == nil
      end
    end)
    :filter(function(config)
      if is_note then
        return true
      else
        return not config.note_action
      end
    end)
    :filter(function(config)
      if not Obsidian.opts.templates.enabled then
        return config.name ~= "template" and config.name ~= "new_from_template"
      end
      return true
    end)
    :filter(function(config)
      if not Obsidian.opts.checkbox.enabled then
        return config.name ~= "toggle_checkbox"
      end
      return true
    end)
    :filter(function(config)
      if not Obsidian.opts.daily_notes.enabled then
        return config.name ~= "dailies"
          and config.name ~= "today"
          and config.name ~= "tomorrow"
          and config.name ~= "yesterday"
      end
      return true
    end)
    :filter(function(config)
      if not Obsidian.opts.agenda.enabled then
        return config.name ~= "agenda"
      end
      return true
    end)
    :filter(function(config)
      if not Obsidian.opts.unique_note.enabled then
        return config.name ~= "unique_note"
      end
      return true
    end)
    :filter(function(config)
      if not Obsidian.opts.sync.enabled then
        return config.name ~= "sync"
      end
      return true
    end)
    :map(function(config)
      return config.name
    end)
    :totable()
end
function M.show_menu(data)
  local is_visual, is_note = data.range ~= 0, in_note()
  local choices = get_commands_by_context(M.commands, is_visual, is_note)

  picker.select(
    choices,
    { prompt = "Obsidian Commands" },
    vim.schedule_wrap(function(items)
      local item = items[1]
      if item then
        return vim.cmd.Obsidian(item)
      else
        vim.notify("Aborted", 3)
      end
    end)
  )
end

---@alias obsidian.CommandConfig obsidian.commands.Config
---@class obsidian.commands.Config
---@field complete function|string|table?
---@field nargs string|integer|?
---@field range boolean|?
---@field func fun(data: obsidian.commands.Args)?
---@field name string?
---@field note_action boolean?

---Register a new command.
---@param name string
---@param config obsidian.commands.Config
M.register = function(name, config)
  if not config.func then
    config.func = function(data)
      local mod = require("obsidian.commands." .. name)
      mod(data)
      return
    end
  end
  config.name = name
  M.commands[name] = config
end

M.install_legacy = legacycommands.install

M.handle_command = function(data)
  local cmd = data.fargs[1]
  table.remove(data.fargs, 1)
  data.args = table.concat(data.fargs, " ")
  local nargs = #data.fargs

  ---@type obsidian.commands.Config?
  local cmdconfig = M.commands[cmd]
  if cmdconfig == nil then
    log.err("Command '" .. cmd .. "' not found")
    return
  end

  local exp_nargs = cmdconfig.nargs
  local range_allowed = cmdconfig.range

  if exp_nargs == "?" then
    if nargs > 1 then
      log.err("Command '" .. cmd .. "' expects 0 or 1 arguments, but " .. nargs .. " were provided")
      return
    end
  elseif exp_nargs == "+" then
    if nargs == 0 then
      log.err("Command '" .. cmd .. "' expects at least one argument, but none were provided")
      return
    end
  elseif exp_nargs ~= "*" and exp_nargs ~= nargs then
    log.err("Command '" .. cmd .. "' expects " .. exp_nargs .. " arguments, but " .. nargs .. " were provided")
    return
  end

  if not range_allowed and data.range > 0 then
    log.error("Command '" .. cmd .. "' does not accept a range")
    return
  end

  local func = assert(cmdconfig.func, "command missing function")
  func(data)
end

---@param arg_lead string
---@param cmdline string
---@param cursor_pos number
M.get_completions = function(arg_lead, cmdline, cursor_pos)
  local obspat = "^['<,'>]*Obsidian[!]?"
  local splitcmd = vim.split(cmdline, " ", { plain = true, trimempty = true })
  local obsidiancmd = splitcmd[2]
  if not obsidiancmd then
    return
  end
  local is_visual = vim.startswith(cmdline, "'<,'>")
  local cmds = get_commands_by_context(M.commands, is_visual, in_note())
  if cmdline:match(obspat .. "%s$") then
    return cmds
  end
  if cmdline:match(obspat .. "%s%S+$") then
    return vim.tbl_filter(function(s)
      return s:sub(1, #obsidiancmd) == obsidiancmd
    end, cmds)
  end
  ---@type obsidian.commands.Config?
  local cmdconfig = M.commands[obsidiancmd]
  if cmdconfig == nil then
    return
  end
  if cmdline:match(obspat .. "%s%S+%s.*$") then
    local complete_type = type(cmdconfig.complete)
    if complete_type == "function" then
      return cmdconfig.complete(arg_lead, cmdline, cursor_pos)
    end
    if complete_type == "table" then
      return vim.tbl_filter(function(s)
        return vim.startswith(s, arg_lead)
      end, cmdconfig.complete)
    end
    if complete_type == "string" then
      local cmd_arg = table.concat(vim.list_slice(splitcmd, 3), " ")
      return vim.fn.getcompletion(cmd_arg, cmdconfig.complete)
    end
  end
end

---@param _ string
---@param cmdline string
---@return string[]
local help_complete = function(_, cmdline)
  local docs_dir = require("obsidian.interfaces.help").get_dir()
  if not docs_dir then
    return {}
  end

  local query = cmdline:match "^%S+%s%S+%s(.*)$" or ""

  local files = vim.fn.globpath(tostring(docs_dir), "*.md", true, true)
  local basenames = vim.tbl_map(function(path)
    return vim.fn.fnamemodify(path, ":t:r")
  end, files)

  if query == "" then
    return basenames
  end

  return vim.fn.matchfuzzy(basenames, query, { limit = 10 })
end

---@param _ string
---@param cmdline string
---@return string[]
local note_complete = function(_, cmdline)
  local search = require "obsidian.search"
  local completions = {}

  local query = cmdline:match "^%S+%s%S+%s(.*)$" or ""

  if query == "" then
    return {}
  end

  -- if there's already partial query that ended with a space, then we should search for the query instead of note names
  local query_results = search.find_notes(query, {})

  for _, note in ipairs(query_results) do
    local path = note.path
    ---@cast path -nil
    local note_path = path:vault_relative_path { strict = true }
    ---@cast note_path -nil
    table.insert(completions, note:display_name() .. "  " .. tostring(note_path))
    if not vim.tbl_isempty(note.aliases) then
      for _, alias in pairs(note.aliases) do
        table.insert(completions, alias .. "  " .. tostring(note_path))
      end
    end
  end

  completions = vim.fn.matchfuzzy(completions, query, { limit = 10 })
  return completions
end

------------------------
---- general action ----
------------------------

M.register("check", { nargs = 0 })

M.register("today", { nargs = "?" })

M.register("yesterday", { nargs = 0 })

M.register("tomorrow", { nargs = 0 })

M.register("dailies", { nargs = "*" })

M.register("agenda", {
  nargs = "*",
  complete = { "day", "week", "month", "year", "todo" },
})

M.register("new", { nargs = "*" })

M.register("open", { nargs = "*", complete = note_complete })

M.register("tags", { nargs = "*" })

M.register("properties", { nargs = "*" })

M.register("search", { nargs = "?" })

M.register("sync", {
  nargs = "?",
  complete = vim.tbl_map(function(action)
    return action.name
  end, require("obsidian.sync")._actions),
})

M.register("new_from_template", { nargs = "*" })

M.register("quick_switch", { nargs = "?" })

M.register("rebuild_cache", { nargs = 0 })

M.register("workspace", { nargs = "?" })

M.register("help", { nargs = "?", complete = help_complete })

M.register("helpgrep", { nargs = "?" })

M.register("unique_note", { nargs = "?" })

M.register("bookmarks", { nargs = 0 })

---------------------
---- note action ----
---------------------

M.register("backlinks", { nargs = 0, note_action = true })

M.register("template", { nargs = "?", note_action = true })

M.register("link_new", { nargs = "?", note_action = true })

M.register("link", { nargs = "?", complete = note_complete, note_action = true })

M.register("links", { nargs = 0, note_action = true })

M.register("follow_link", { nargs = "?", note_action = true })

M.register("toggle_checkbox", { nargs = 0, range = true, note_action = true })

M.register("rename", { nargs = "?", note_action = true })

M.register("paste_img", { nargs = "?", note_action = true })

M.register("extract_note", { nargs = "?", range = true, note_action = true })

M.register("toc", { nargs = 0, note_action = true })

M.register("footnotes", { nargs = 0, note_action = true })

return M
