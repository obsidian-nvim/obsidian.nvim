local vim_uri = require("obsidian.compat").uri
local fs_util = require "obsidian.util.fs"
local link = require "obsidian.link"
local api = require "obsidian.api"
local picker_util = require "obsidian.picker.util"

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

---@param opts obsidian.picker.FindOpts
---@param vault string
---@param dir string
---@return boolean handled
M.find_files = function(opts, vault, dir)
  local cache = require "obsidian.cache"

  local show_existing_only = opts.show_existing_only ~= false
  local show_attachments = opts.show_attachments == true

  local function show(inventory)
    local query = opts.query and vim.trim(opts.query) or nil
    if query == "" then
      query = nil
    end
    local query_lower = query and string.lower(query) or nil

    ---@type obsidian.picker.Entry[]
    local entries = {}
    local notes = inventory.notes
    local attachments = inventory.attachments

    ---@param text string
    ---@param path string
    ---@param user_data obsidian.picker.EntryUserData
    ---@return obsidian.picker.Entry?
    local function add_entry(text, path, user_data)
      if query_lower and not string.find(string.lower(text), query_lower, 1, true) then
        return
      end
      local entry = {
        text = text,
        filename = path,
        user_data = user_data,
      }
      entries[#entries + 1] = entry
      return entry
    end

    for path, note in pairs(notes) do
      if fs_util.is_subpath(path, dir) then
        local rel_path = assert(vim.fs.relpath(vault, path)):gsub("%.md$", "")
        local user_data = entry_user_data(false, false)
        add_entry(rel_path, path, user_data)
        for _, alias in ipairs(note.aliases or {}) do
          add_entry(rel_path .. " | " .. alias, path, user_data)
        end
      end
    end
    if show_attachments then
      for path in pairs(attachments) do
        if fs_util.is_subpath(path, dir) then
          add_entry(assert(vim.fs.relpath(vault, path)), path, entry_user_data(true, false))
        end
      end
    end

    for _, missing in ipairs(inventory.unresolved or {}) do
      if show_attachments or not missing.attachment then
        local path = missing.attachment_path
          or link.missing_link_path(missing.raw_target, missing.references[1].filename)
        if path and fs_util.is_subpath(path, dir) then
          add_entry(missing.text, path, entry_user_data(missing.attachment, true, missing.references, missing.target))
        end
      end
    end

    local pick_query = opts.query
    if query and #entries > 0 then
      pick_query = nil
    end

    local picker = require "obsidian.picker"

    picker.select(entries, {
      prompt = opts.prompt_title,
      allow_multiple = true,
      -- The cache has already applied the initial query case-insensitively.
      -- Don't pass it through, since some pickers would filter again case-sensitively.
      query = pick_query,
      query_mappings = opts.query_mappings,
      selection_mappings = opts.selection_mappings,
      preview_item = function(entry)
        return preview_picker_entry(entry, vault)
      end,
    }, function(items)
      local paths = vim.tbl_filter(
        function(path)
          return path ~= nil
        end,
        vim.tbl_map(function(item)
          return item["filename"]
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

  if show_existing_only then
    cache.when_ready(function()
      show { notes = cache.notes.all(), attachments = show_attachments and cache.attachments.all() or {} }
    end)
  else
    require("obsidian.search.unresolved_index").get(vault, show)
  end

  return true
end

return M
