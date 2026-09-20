local picker_util = require "obsidian.picker.util"
local Workspace = require "obsidian.workspace"
local icons = require "obsidian.icons"
local log = require "obsidian.log"
local PickerName = require("obsidian.types").Picker
local Mappings = require "obsidian.picker.mappings"
local Path = require "obsidian.path"
local search = require "obsidian.search"
local filetypes = require "obsidian.filetypes"

---@alias obsidian.Picker obsidian.picker.Module
---@class obsidian.picker.Module
---@field find_files fun(opts: obsidian.picker.FindOpts|?)
---@field find_attachments fun(opts: obsidian.picker.AttachmentOpts|?)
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
---@class obsidian.picker.FindOpts
---
---@field prompt_title string|?
---@field dir string|obsidian.Path|?
---@field callback fun(paths: string[])|?
---@field no_default_mappings boolean|?
---@field query string|?
---@field query_mappings obsidian.picker.MappingTable|?
---@field selection_mappings obsidian.picker.MappingTable|?
---@field include_non_markdown boolean|?
---@field show_existing_only boolean|?
---@field show_attachments boolean|?

---@alias obsidian.PickerAttachmentOpts obsidian.picker.AttachmentOpts
---@class obsidian.picker.AttachmentOpts
---
---@field prompt_title string|?
---@field dir string|obsidian.Path|?
---@field query string|?
---@field callback fun(paths: string[])|?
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
---@class obsidian.picker.EntryUserData
---@field attachment boolean|?
---@field missing boolean|?
---@field references obsidian.api.NoteCreationReference[]|?
---@field target string|?
---
---@alias obsidian.PickerPickOpts obsidian.picker.PickOpts
---@class obsidian.picker.PickOpts: obsidian.picker.SelectOpts
---
---@field prompt_title string|?
---@field callback fun(value: obsidian.picker.Entry, ...: obsidian.picker.Entry)|?

------------------------------------------------------------------
--- Concrete methods with a default implementation subclasses. ---
------------------------------------------------------------------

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

--- Find files using the shared filesystem iterator and present them with the active picker.
---
---@param opts obsidian.picker.FindOpts?
local find_files = function(opts)
  opts = opts or {}

  if require("obsidian.picker.references").find_files(opts) then
    return
  end

  -- search.find_async() resolves its root before enumerating files. Use the
  -- same canonical root here so aliases such as macOS's /var -> /private/var
  -- and Windows short paths remain relative to the picker directory.
  local dir = Path.new(opts.dir or Workspace.dir()):resolve { strict = true }
  local paths = {}

  search.find_async(dir, nil, {
    sort_by = Obsidian.opts.search.sort_by,
    sort_reversed = Obsidian.opts.search.sort_reversed,
    include_non_markdown = opts.include_non_markdown,
  }, function(path)
    paths[#paths + 1] = path
  end, function(code)
    if code ~= 0 then
      log.err("Failed to enumerate files in '%s'", dir)
      return
    end

    M.select(paths, {
      prompt = opts.prompt_title,
      allow_multiple = true,
      query = opts.query,
      query_mappings = opts.query_mappings,
      selection_mappings = opts.selection_mappings,
      format_item = function(path)
        return icons.get_path_icon(path) .. " " .. tostring(Path.new(path):relative_to(dir))
      end,
      preview_item = picker_util.preview_path,
    }, function(items)
      local callback = opts.callback or picker_util.open_notes
      callback(items)
    end)
  end)
end

M.find_files = find_files

--- Choose and switch to a configured workspace.
M.workspaces = function()
  ---@type obsidian.picker.Entry[]
  local items = {}
  for _, ws in ipairs(Workspace.list()) do
    if ws.name ~= ".obsidian.wiki" then
      items[#items + 1] = { user_data = ws, text = tostring(ws), filename = tostring(ws.path) }
    end
  end
  M.select(items, {
    prompt = "Obsidian Workspace",
    preview_item = function(entry)
      return M.preview_path(entry.filename)
    end,
  }, function(choices)
    if choices and choices[1] then
      Workspace.set(choices[1].user_data)
    end
  end)
end

--- Find notes by filename.
---
---@param opts { prompt_title: string|?, query: string|?, callback: fun(paths: string[])|?, no_default_mappings: boolean|?, dir: string|obsidian.Path|?, show_existing_only: boolean|?, show_attachments: boolean|? }|? Options.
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
    dir = opts.dir,
    callback = opts.callback,
    no_default_mappings = opts.no_default_mappings,
    query_mappings = query_mappings,
    selection_mappings = selection_mappings,
    show_existing_only = opts.show_existing_only,
    show_attachments = opts.show_attachments,
  }
end

--- Find attachments in a directory and open selected files externally by default.
---
---@param opts obsidian.PickerAttachmentOpts|?
M.find_attachments = function(opts)
  state.calling_bufnr = vim.api.nvim_get_current_buf()
  opts = opts or {}

  local dir = Path.new(opts.dir or api.resolve_workspace_dir()):resolve { strict = true }
  local query = opts.query and vim.trim(opts.query):lower() or nil
  if query == "" then
    query = nil
  end

  local entries = {}
  return search.find_async(dir, nil, {
    sort_by = Obsidian.opts.search.sort_by,
    sort_reversed = Obsidian.opts.search.sort_reversed,
    include_non_markdown = true,
  }, function(path)
    if not filetypes.is_attachment(path) then
      return
    end

    local rel_path = tostring(Path.new(path):relative_to(dir))
    if query and not rel_path:lower():find(query, 1, true) then
      return
    end

    entries[#entries + 1] = {
      filename = path,
      text = rel_path,
      user_data = { attachment = true },
    }
  end, function(code)
    if code ~= 0 then
      log.err("Failed to enumerate attachments in '%s'", dir)
      return
    end

    M.select(entries, {
      prompt = opts.prompt_title or "Attachments",
      allow_multiple = true,
      query_mappings = opts.query_mappings,
      selection_mappings = opts.selection_mappings,
      -- The initial query is applied above so it also matches directories.
      query = nil,
      format_item = picker_util.make_display,
      preview_item = function(entry)
        local stat = vim.uv.fs_stat(entry.filename)
        local preview_buf = vim.api.nvim_create_buf(false, true)
        vim.bo[preview_buf].bufhidden = "wipe"
        vim.bo[preview_buf].filetype = "markdown"
        vim.print {
          "# " .. entry.text,
          "",
          "- Type: "
            .. (filetypes.extension(entry.filename) ~= "" and filetypes.extension(entry.filename) or "unknown"),
          "- Size: " .. (stat and stat.size or 0) .. " bytes",
        }
        vim.api.nvim_buf_set_lines(preview_buf, 0, -1, false, {
          "# " .. entry.text,
          "",
          "- Type: "
            .. (filetypes.extension(entry.filename) ~= "" and filetypes.extension(entry.filename) or "unknown"),
          "- Size: " .. (stat and stat.size or 0) .. " bytes",
        })
        return { buf = preview_buf }
      end,
    }, function(items)
      local paths = vim.tbl_map(function(item)
        return item.filename
      end, items or {})
      if opts.callback then
        opts.callback(paths)
      else
        for _, path in ipairs(paths) do
          vim.ui.open(path)
        end
      end
    end)
  end)
end

--- Grep search in notes.
---
---@param opts { prompt_title: string|?, query: string|?, callback: fun(entries: obsidian.picker.Entry[])|?, no_default_mappings: boolean|?, dir: string|obsidian.Path|? }|? Options.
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
    dir = opts.dir or Workspace.dir(),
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
    local bufnr = vim.api.nvim_get_current_buf()
    mappings[note_mappings.insert_link] = {
      desc = "insert link",
      callback = function(entry)
        if vim.api.nvim_buf_is_valid(bufnr) then
          vim.api.nvim_buf_call(bufnr, function()
            Mappings.insert_link(entry)
          end)
        end
      end,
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
