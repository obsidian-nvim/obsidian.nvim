local picker_util = require "obsidian.picker.util"
local api = require "obsidian.api"
local log = require "obsidian.log"
local PickerName = require("obsidian.types").Picker
local Mappings = require "obsidian.picker.mappings"
local search = require "obsidian.search"
local fs_util = require "obsidian.util.fs"

---@alias obsidian.Picker obsidian.picker.Module
---@class obsidian.picker.Module
---@field find_files fun(opts: obsidian.picker.FindOpts|?)
---@field grep fun(opts: obsidian.picker.GrepOpts|?)
---@field select fun(items: any[], opts: obsidian.picker.SelectOpts|?, on_choice: fun(choices: any[])|?)
---@field pick fun(values: obsidian.picker.Entry[]|string[], opts: obsidian.picker.PickOpts|?)
local M = {
  preview_path = picker_util.preview_path,
}

local state = {}
M.state = state

local picker_modules = {
  [string.lower(PickerName.telescope)] = "telescope",
  [string.lower(PickerName.fzf_lua)] = "fzf-lua",
  [string.lower(PickerName.mini)] = "mini.pick",
  [string.lower(PickerName.snacks)] = "snacks.picker",
}

local picker_order = { PickerName.telescope, PickerName.fzf_lua, PickerName.mini, PickerName.snacks }

---@param picker_name string
---@return boolean
local function picker_available(picker_name)
  local module = picker_modules[string.lower(picker_name)]
  if not module then
    return false
  end
  local ok = pcall(require, module)
  return ok
end

-------------------------------------------------------------------
--- Abstract methods that need to be implemented by subclasses. ---
-------------------------------------------------------------------

---@alias obsidian.PickerMappingOpts obsidian.picker.MappingOpts
---@class obsidian.picker.MappingOpts
---
---@field desc string
---@field callback fun(...: any)
---@field fallback_to_query boolean|?
---@field keep_open boolean|?
---@field allow_multiple boolean|?

---@alias obsidian.PickerMappingTable obsidian.picker.MappingTable
---@alias obsidian.picker.MappingTable table<string, obsidian.picker.MappingOpts>

---@alias obsidian.PickerFindOpts obsidian.picker.FindOpts
---@class obsidian.picker.FindOpts: obsidian.search.FindFilesOpts
---
---@field prompt_title string|?
---@field callback fun(paths: string[])|?
---@field no_default_mappings boolean|?
---@field query_mappings obsidian.picker.MappingTable|?
---@field selection_mappings obsidian.picker.MappingTable|?

---@alias obsidian.PickerGrepOpts obsidian.picker.GrepOpts
---@class obsidian.picker.GrepOpts
---
---@field prompt_title string|?
---@field dir string|obsidian.Path
---@field query string|?
---@field callback fun(entries: obsidian.picker.Entry[])|?
---@field no_default_mappings boolean|?
---@field query_mappings obsidian.picker.MappingTable|?
---@field selection_mappings obsidian.picker.MappingTable|?
---@field cmd string[]

---@alias obsidian.PickerEntry obsidian.picker.Entry
---@alias obsidian.picker.Entry vim.quickfix.entry

---@alias obsidian.picker.PreviewSpec { buf: integer, pos: [integer,integer]?, pos_end: [integer,integer]? }
---@alias obsidian.ui_select_preview_spec obsidian.picker.PreviewSpec

---@alias obsidian.PickerSelectOpts obsidian.picker.SelectOpts
---@class obsidian.picker.SelectOpts
---
---@field prompt string|?
---@field kind string|?
---@field allow_multiple boolean|?
---@field no_default_mappings boolean|?
---@field query_mappings obsidian.picker.MappingTable|?
---@field selection_mappings obsidian.picker.MappingTable|?
---@field format_item (fun(value: any): string)|?
---@field preview_item (fun(value: any): obsidian.picker.PreviewSpec)?
---@field query string|?
---
---@alias obsidian.PickerEntryUserData obsidian.picker.EntryUserData
---@alias obsidian.picker.EntryUserData obsidian.search.FileData
---
---@alias obsidian.PickerPickOpts obsidian.picker.PickOpts
---@class obsidian.picker.PickOpts: obsidian.picker.SelectOpts
---
---@field prompt_title string|?
---@field callback fun(value: obsidian.picker.Entry, ...: obsidian.picker.Entry)|?

------------------------------------------------------------------
--- Concrete methods with a default implementation subclasses. ---
------------------------------------------------------------------

---@param path string
---@return string
local function vault_relative_path(path)
  return fs_util.relpath(tostring(Obsidian.dir), path) or path
end

---@param entry obsidian.picker.Entry
---@return obsidian.picker.PreviewSpec
local function preview_file_entry(entry)
  local data = entry.user_data or {}
  if not data.missing and entry.filename then
    return picker_util.preview_path(entry.filename)
  end

  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  if data.missing then
    local references = vim.deepcopy(data.references or {})
    table.sort(references, function(a, b)
      local a_path = vault_relative_path(a.filename)
      local b_path = vault_relative_path(b.filename)
      if a_path ~= b_path then
        return a_path < b_path
      elseif a.lnum ~= b.lnum then
        return a.lnum < b.lnum
      else
        return a.col < b.col
      end
    end)

    local lines = {}
    for i, reference in ipairs(references) do
      if i > 1 then
        lines[#lines + 1] = ""
      end
      lines[#lines + 1] = ("%s:%d:%d"):format(vault_relative_path(reference.filename), reference.lnum, reference.col)
      lines[#lines + 1] = ""
      lines[#lines + 1] = "```markdown"
      lines[#lines + 1] = reference.raw
      lines[#lines + 1] = "```"
    end
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.bo[buf].filetype = "markdown"
  end

  return { buf = buf }
end

---@param items obsidian.picker.Entry[]
---@param opts obsidian.picker.FindOpts
local function handle_file_selection(items, opts)
  if #items == 0 then
    return
  end

  local paths = vim.tbl_filter(
    function(path)
      return path ~= nil
    end,
    vim.tbl_map(function(item)
      return item.filename
    end, items)
  )
  if opts.callback then
    opts.callback(paths)
    return
  end

  local selected_notes = {}
  for _, item in ipairs(items) do
    local path = item.filename
    local data = item.user_data or {}
    if path and data.attachment and data.missing then
      require("obsidian.actions").add_attachment(nil, {
        insert = false,
        bufnr = state.calling_bufnr,
        dst = path,
      })
    elseif path and data.attachment then
      vim.ui.open(path)
    elseif path and data.missing then
      local choice = api.confirm("How to handle missing reference?", "&Create New Note\n&Open References")
      if choice == "Create New Note" then
        local location = data.target or vault_relative_path(path):gsub("%.md$", "")
        api.create_new_note(location, function(locations)
          if locations and locations[1] then
            api.open_note(vim.uri_to_fname(locations[1].uri))
          end
        end, {
          references = data.references,
          source_path = data.references and data.references[1] and data.references[1].filename or nil,
        })
      elseif choice == "Open References" then
        M.select(data.references or {}, { prompt = "Unresolved References" }, function(choices)
          if choices and #choices > 0 then
            picker_util.open_notes(choices)
          end
        end)
      end
    elseif path then
      selected_notes[#selected_notes + 1] = item
    end
  end
  picker_util.open_notes(selected_notes)
end

---@param entries obsidian.picker.Entry[]
---@param opts obsidian.picker.FindOpts
---@param query_applied boolean
local function present_file_entries(entries, opts, query_applied)
  local pick_query = opts.query
  if query_applied and #entries > 0 then
    pick_query = nil
  end

  M.select(entries, {
    prompt = opts.prompt_title,
    allow_multiple = true,
    query = pick_query,
    query_mappings = opts.query_mappings,
    selection_mappings = opts.selection_mappings,
    format_item = picker_util.make_display,
    preview_item = preview_file_entry,
  }, function(items)
    if items then
      handle_file_selection(items, opts)
    end
  end)
end

--- Backwards-compatible shim for the old picker API.
---
---@param values string[]|obsidian.picker.Entry[] Items to pick from.
---@param opts obsidian.picker.PickOpts|? Options.
local pick = function(values, opts)
  opts = opts or {}

  local select_opts = vim.tbl_extend("force", {}, opts, {
    prompt = opts.prompt or opts.prompt_title,
    callback = nil,
    prompt_title = nil,
  })

  return M.select(values, select_opts, function(choices)
    if not choices or #choices == 0 then
      return
    end

    if opts.callback then
      choices = vim.tbl_map(function(choice)
        if type(choice) == "string" then
          return { value = choice, user_data = choice, text = choice }
        else
          return choice
        end
      end, choices)
      opts.callback(unpack(choices))
    else
      picker_util.open_notes(choices)
    end
  end)
end

M.pick = pick

--- Present file search results with the active picker.
---@param opts obsidian.picker.FindOpts?
local find_files = function(opts)
  opts = opts or {}

  search.find_files(opts, function(entries, query_applied)
    present_file_entries(entries, opts, query_applied)
  end)
end

M.find_files = find_files

--- Find notes by filename.
---
---@param opts { prompt_title: string|?, query: string|?, callback: fun(paths: string[])|?, no_default_mappings: boolean|?, dir: obsidian.Path|?, show_existing_only: boolean|?, show_attachments: boolean|? }|? Options.
---
--- Options:
---  `prompt_title`: Title for the prompt window.
---  `callback`: Callback to run with the selected note paths.
---  `no_default_mappings`: Don't apply picker's default mappings.
M.find_notes = function(opts)
  state.calling_bufnr = vim.api.nvim_get_current_buf()

  opts = opts or {}

  local query_mappings
  local selection_mappings
  if not opts.no_default_mappings then
    query_mappings = M._note_query_mappings()
    selection_mappings = M._note_selection_mappings()
  end

  return M.find_files {
    query = opts.query,
    prompt_title = opts.prompt_title or "Notes",
    dir = opts.dir or api.resolve_workspace_dir(),
    callback = opts.callback,
    no_default_mappings = opts.no_default_mappings,
    query_mappings = query_mappings,
    selection_mappings = selection_mappings,
    show_existing_only = opts.show_existing_only,
    show_attachments = opts.show_attachments,
  }
end

--- Grep search in notes.
---
---@param opts { prompt_title: string|?, query: string|?, callback: fun(entries: obsidian.picker.Entry[])|?, no_default_mappings: boolean|?, dir: obsidian.Path|? }|? Options.
---
--- Options:
---  `prompt_title`: Title for the prompt window.
---  `query`: Initial query to grep for.
---  `callback`: Callback to run with the selected entries.
---  `no_default_mappings`: Don't apply picker's default mappings.
M.grep_notes = function(opts)
  state.calling_bufnr = vim.api.nvim_get_current_buf()

  opts = opts or {}

  local query_mappings
  local selection_mappings
  if not opts.no_default_mappings then
    query_mappings = M._note_query_mappings()
    selection_mappings = M._note_selection_mappings()
  end

  M.grep {
    cmd = search.build_grep_cmd(),
    prompt_title = opts.prompt_title or "Grep notes",
    dir = opts.dir or api.resolve_workspace_dir(),
    query = opts.query,
    callback = opts.callback,
    no_default_mappings = opts.no_default_mappings,
    query_mappings = query_mappings,
    selection_mappings = selection_mappings,
  }
end

--- Removed picker API. Use `picker.select` directly.
M.pick_note = function()
  error "picker.pick_note has been removed; use picker.select instead"
end

--------------------------------
--- Concrete helper methods. ---
--------------------------------

---@param key string|?
---@return boolean
local function key_is_set(key)
  if key ~= nil and string.len(key) > 0 then
    return true
  else
    return false
  end
end

--- Get query mappings to use for `find_notes()` or `grep_notes()`.
---@return obsidian.picker.MappingTable
M._note_query_mappings = function()
  ---@type obsidian.picker.MappingTable
  local mappings = {}

  local note_mappings = Obsidian.opts.picker.note_mappings or {}
  if key_is_set(note_mappings.new) then
    mappings[note_mappings.new] = {
      desc = "new",
      callback = Mappings.new_note,
    }
  end

  return mappings
end

--- Get selection mappings to use for `find_notes()` or `grep_notes()`.
---@return obsidian.picker.MappingTable
M._note_selection_mappings = function()
  ---@type obsidian.picker.MappingTable
  local mappings = {}

  local note_mappings = Obsidian.opts.picker.note_mappings or {}
  if key_is_set(note_mappings.insert_link) then
    mappings[note_mappings.insert_link] = {
      desc = "insert link",
      callback = Mappings.insert_link,
    }
  end

  if key_is_set(note_mappings.bookmark) then
    mappings[note_mappings.bookmark] = {
      desc = "bookmark",
      callback = Mappings.bookmark,
    }
  end

  return mappings
end

--- Get selection mappings to use for `pick_tag()`.
---@return obsidian.picker.MappingTable
M._tag_selection_mappings = function()
  ---@type obsidian.picker.MappingTable
  local mappings = {}

  local tag_mappings = Obsidian.opts.picker.tag_mappings or {}
  if key_is_set(tag_mappings.tag_note) then
    mappings[tag_mappings.tag_note] = {
      desc = "tag note",
      callback = Mappings.tag_note,
      fallback_to_query = true,
      keep_open = true,
      allow_multiple = true,
    }
  end

  if key_is_set(tag_mappings.insert_tag) then
    mappings[tag_mappings.insert_tag] = {
      desc = "insert tag",
      callback = Mappings.insert_tag,
      fallback_to_query = true,
    }
  end

  return mappings
end

local function patch(modname)
  local picker = require(modname)
  for name, f in pairs(picker) do
    if name ~= "pick" then
      M[name] = f
    end
  end
end

---@param picker_name obsidian.config.Picker|?
---@return string
local function picker_module(picker_name)
  if picker_name == string.lower(PickerName.telescope) then
    return "obsidian.picker.telescope"
  elseif picker_name == string.lower(PickerName.mini) then
    return "obsidian.picker.mini"
  elseif picker_name == string.lower(PickerName.fzf_lua) then
    return "obsidian.picker.fzf"
  elseif picker_name == string.lower(PickerName.snacks) then
    return "obsidian.picker.snacks"
  else
    return "obsidian.picker.default"
  end
end

local function resolve_picker()
  if state.picker_resolved then
    return
  end

  local picker_name = state.picker_name
  if picker_name then
    if not picker_available(picker_name) then
      log.warn_once('Configured picker "%s" is not available; falling back to native picker', picker_name)
      patch "obsidian.picker.default"
      state.picker_resolved = true
      return
    end
  else
    for _, name in ipairs(picker_order) do
      if picker_available(name) then
        picker_name = string.lower(name)
        break
      end
    end
  end

  patch(picker_module(picker_name))
  state.picker_resolved = true
end

---@param method string
---@return function
local function lazy_picker_method(method)
  local lazy_method
  lazy_method = function(...)
    resolve_picker()
    local resolved_method = M[method]
    if resolved_method == lazy_method then
      error(string.format("picker method '%s' is not implemented", method))
    end
    return resolved_method(...)
  end
  return lazy_method
end

--- Get the default Picker.
---
---@param picker_name obsidian.config.Picker|"snacks.pick"|false|?
M.get = function(picker_name)
  state.picker_resolved = false
  state.picker_name = nil
  M.pick = pick

  if picker_name == false then
    patch "obsidian.picker.default"
    state.picker_resolved = true
    return M
  end

  if picker_name then
    local name = string.lower(picker_name)
    state.picker_name = name == "snacks.pick" and PickerName.snacks or name
  end

  M.find_files = find_files
  M.grep = lazy_picker_method "grep"
  M.select = lazy_picker_method "select"

  return M
end

return M
