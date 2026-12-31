local vim_uri = require("obsidian.compat").uri
local link = require "obsidian.link"
local api = require "obsidian.api"
local picker_util = require "obsidian.picker.util"

local Workspace = require "obsidian.workspace"
local Path = require "obsidian.path"
local M = {}

---@param entry obsidian.picker.Entry
---@return obsidian.picker.PreviewSpec
local function preview_picker_entry(entry, vault)
  local data = entry.user_data or {}
  if not data.missing and entry.filename then
    return picker_util.preview_path(entry.filename)
  end

  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  if data.missing then
    local lines = require "obsidian.reference_preview"(vault, data.references or {})
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.bo[buf].filetype = "markdown"
  end

  return { buf = buf }
end

---@param is_attachment boolean
---@param missing boolean
---@param references obsidian.api.NoteCreationReference[]?
---@param target string?
---@return obsidian.picker.EntryUserData
local function entry_user_data(is_attachment, missing, references, target)
  return {
    attachment = is_attachment,
    missing = missing,
    references = references,
    target = target,
  }
end

-- Rows and unresolved groups are replaced, not mutated. Retain presentation
-- work only while the index still owns the corresponding input.
local prepared = setmetatable({}, { __mode = "k" })
local destinations = setmetatable({}, { __mode = "k" })

-- Selection mappings and directory scoping need a predicted filename. Keep
-- predictions out of completion, and reuse them across opens of this picker.
local function missing_entry(missing, dir, scope)
  local known = destinations[missing]
  if known and vim.deep_equal(known.scope, scope) then
    return known.entry
  end
  local path, target
  local references, predictions, by_source = {}, {}, {}
  for _, reference in ipairs(missing.references) do
    -- Multiple links to the same target in a source directory have the same
    -- creation context. Don't repeat workspace and base-directory resolution.
    local key = vim.fs.dirname(reference.filename) .. "\0" .. reference.target
    local destination = missing.attachment_path or by_source[key]
    if not destination then
      destination = link.missing_destination_path(reference.target, reference.filename, predictions)
      by_source[key] = destination
    end
    if destination and vim.fs.relpath(dir, destination) then
      -- The first source determines where to create the note, not which links to update.
      if not path then
        path, target = destination, reference.target
      end
      references[#references + 1] = reference
    end
  end
  if path then
    local entry = {
      text = missing.text,
      filename = path,
      user_data = entry_user_data(missing.attachment, true, references, target),
    }
    destinations[missing] = { scope = scope, entry = entry }
    return entry
  end
end

local function entries_for(inventory, vault, dir, kinds)
  local opts = Workspace.options(Workspace.find(vault))
  local scope = {
    dir,
    opts.new_notes_location,
    opts.notes_subdir,
    opts.daily_notes.folder,
    opts.note_id_func,
    opts.note_path_func,
    vim.fn.getcwd(),
  }
  local key = { inventory.revision, scope, kinds, opts.search.sort_by, opts.search.sort_reversed }
  local previous = prepared[inventory]
  if previous and vim.deep_equal(previous.key, key) then
    return previous.entries
  end
  ---@type obsidian.picker.Entry[]
  local entries = {}

  ---@param text string
  ---@param path string
  ---@param user_data obsidian.picker.EntryUserData
  local function add_entry(text, path, user_data)
    entries[#entries + 1] = {
      text = text,
      filename = path,
      user_data = user_data,
    }
  end

  local paths = {}
  local function add_paths(rows)
    for path in pairs(rows) do
      if dir == vault or vim.fs.relpath(dir, path) then
        paths[#paths + 1] = path
      end
    end
  end
  if kinds.notes then
    add_paths(inventory.notes)
  end
  if kinds.attachments then
    add_paths(inventory.attachments)
  end
  if not inventory.cached or not kinds.notes then
    paths = require("obsidian.fs").sort_paths(paths, {
      sort_by = opts.search.sort_by,
      sort_reversed = opts.search.sort_reversed,
    })
  end

  for _, path in ipairs(paths) do
    local note = inventory.notes[path]
    if note then
      local rel_path = assert(vim.fs.relpath(vault, path)):gsub("%.md$", "")
      local user_data = entry_user_data(false, false)
      add_entry(rel_path, path, user_data)
      for _, alias in ipairs(note.aliases or {}) do
        add_entry(rel_path .. " | " .. alias, path, user_data)
      end
    else
      add_entry(assert(vim.fs.relpath(vault, path)), path, entry_user_data(true, false))
    end
  end

  for _, missing in ipairs(inventory.unresolved or {}) do
    local entry = missing_entry(missing, dir, scope)
    if entry then
      entries[#entries + 1] = entry
    end
  end
  prepared[inventory] = { key = key, entries = entries }
  return entries
end

---@param opts obsidian.picker.FindOpts
---@return boolean handled
M.find_files = function(opts)
  if opts.include_non_markdown then
    return false
  end
  local kinds = {
    notes = opts.show_notes ~= false,
    attachments = opts.show_attachments == true,
    unresolved = opts.show_unresolved == true,
  }
  if not (kinds.notes or kinds.attachments or kinds.unresolved) then
    if opts.callback then
      opts.callback {}
    end
    return true
  end

  local cache = require "obsidian.cache"
  local dir = tostring(Path.new(opts.dir or Workspace.dir()):resolve())
  local cached = cache.is_enabled(dir)
  if not cached and not kinds.unresolved and not kinds.attachments then
    return false
  end
  local vault = tostring(Path.new(Workspace.dir(dir)):resolve())
  if not vim.fs.relpath(vault, dir) then
    return false
  end
  local function show(inventory)
    local entries = entries_for(inventory, vault, dir, kinds)
    local query = opts.query and vim.trim(opts.query):lower() or ""
    if query ~= "" then
      entries = vim.tbl_filter(function(entry)
        return entry.text:lower():find(query, 1, true) ~= nil
      end, entries)
    end
    if #entries == 0 and not kinds.notes and not kinds.unresolved then
      require("obsidian.log").info "No matching attachments"
      return
    end
    local pick_query = opts.query
    if query ~= "" and #entries > 0 then
      pick_query = nil
    end

    local picker = require "obsidian.picker"

    picker.select(entries, {
      prompt = opts.prompt_title,
      allow_multiple = true,
      -- The index view has already applied the initial query case-insensitively.
      -- Don't pass it through, since some pickers would filter again case-sensitively.
      query = pick_query,
      query_mappings = opts.query_mappings,
      selection_mappings = opts.selection_mappings,
      preview_item = function(entry)
        return preview_picker_entry(entry, vault)
      end,
    }, function(items)
      local selected_paths = vim.tbl_filter(
        function(path)
          return path ~= nil
        end,
        vim.tbl_map(function(item)
          return item["filename"]
        end, items)
      )
      if opts.callback then
        opts.callback(selected_paths)
        return
      end

      local selected_notes = {}
      for _, item in ipairs(items) do
        local path = item.filename
        local data = item.user_data or {}
        local is_missing_attachment = data.attachment and data.missing
        if path and is_missing_attachment then
          require("obsidian.actions").add_attachment(nil, {
            insert = false,
            bufnr = require("obsidian.picker").state.calling_bufnr,
            dst = path,
          })
        elseif path and data.attachment then
          vim.ui.open(path)
        elseif path and data.missing then
          local choice = api.confirm("How to handle missing reference?", "&Create New Note\n&Open References")
          if choice == "Create New Note" then
            local location = data.target or assert(vim.fs.relpath(vault, path)):gsub("%.md$", "")
            api.create_new_note(location, function(locations)
              if locations and locations[1] then
                api.open_note(vim_uri.to_fname(locations[1].uri))
              end
            end, {
              references = data.references,
              source_path = data.references and data.references[1] and data.references[1].filename or nil,
            })
          elseif choice == "Open References" then
            picker.select(data.references, { prompt = "Unresolved References" }, function(choices)
              picker_util.open_notes(choices)
            end)
          end
        elseif path then
          selected_notes[#selected_notes + 1] = item
        end
      end
      picker_util.open_notes(selected_notes)
    end)
  end

  local function collect()
    require("obsidian.search.reference_index").get(vault, {
      attachments = kinds.attachments,
      unresolved = kinds.unresolved,
    }, show)
  end
  if cached then
    cache.when_ready(collect)
  else
    collect()
  end

  return true
end

return M
