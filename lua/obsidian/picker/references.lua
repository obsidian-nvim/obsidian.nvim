local vim_uri = require("obsidian.compat").uri
local fs_util = require "obsidian.util.fs"
local link = require "obsidian.link"
local api = require "obsidian.api"
local picker_util = require "obsidian.picker.util"

local Workspace = require "obsidian.workspace"
local Path = require "obsidian.path"
local M = {}

---@param entry obsidian.picker.Entry
---@return obsidian.picker.PreviewSpec
local function preview_picker_entry(entry, vault)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"

  local data = entry.user_data or {}
  if data.missing then
    local references = vim.deepcopy(data.references or {})
    table.sort(references, function(a, b)
      if a.filename ~= b.filename then
        return a.filename < b.filename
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
      lines[#lines + 1] = ("%s:%d:%d"):format(vim.fs.relpath(vault, reference.filename), reference.lnum, reference.col)
      lines[#lines + 1] = ""
      lines[#lines + 1] = "```markdown"
      lines[#lines + 1] = reference.raw
      lines[#lines + 1] = "```"
    end
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.bo[buf].filetype = "markdown"
  elseif entry.filename then
    return picker_util.preview_path(entry.filename)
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
    if destination and not path and fs_util.is_subpath(destination, dir) then
      path, target = destination, reference.target
    end
    if path and destination == path then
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

local function entries_for(inventory, vault, dir, show_attachments)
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
  local key = { inventory.revision, scope, show_attachments, opts.search.sort_by, opts.search.sort_reversed }
  local previous = prepared[inventory]
  if previous and vim.deep_equal(previous.key, key) then
    return previous.entries
  end
  ---@type obsidian.picker.Entry[]
  local entries = {}
  local notes = inventory.notes
  local attachments = inventory.attachments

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
  for path in pairs(notes) do
    if dir == vault or fs_util.is_subpath(path, dir) then
      paths[#paths + 1] = path
    end
  end
  if show_attachments then
    for path in pairs(attachments) do
      if dir == vault or fs_util.is_subpath(path, dir) then
        paths[#paths + 1] = path
      end
    end
  end
  if inventory.cached == false then
    paths = require("obsidian.fs").sort_paths(paths, {
      sort_by = opts.search.sort_by,
      sort_reversed = opts.search.sort_reversed,
    })
  end

  for _, path in ipairs(paths) do
    local note = notes[path]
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
    if show_attachments or not missing.attachment then
      local entry = missing_entry(missing, dir, scope)
      if entry then
        entries[#entries + 1] = entry
      end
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
  local cache = require "obsidian.cache"
  local dir = tostring(Path.new(opts.dir or Workspace.dir()):resolve())
  local cached = cache.is_enabled(dir)
  if not cached and opts.show_existing_only ~= false and not opts.show_attachments then
    return false
  end
  local vault = tostring(Path.new(Workspace.dir(dir)):resolve())
  if not fs_util.is_subpath(dir, vault) then
    return false
  end
  local function show(inventory)
    local entries = entries_for(inventory, vault, dir, opts.show_attachments == true)
    local query = opts.query and vim.trim(opts.query):lower() or ""
    if query ~= "" then
      entries = vim.tbl_filter(function(entry)
        return entry.text:lower():find(query, 1, true) ~= nil
      end, entries)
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
    require("obsidian.search.reference_index").get(
      vault,
      { attachments = opts.show_attachments, unresolved = opts.show_existing_only == false },
      show
    )
  end
  if cached then
    cache.when_ready(collect)
  else
    collect()
  end

  return true
end

return M
