local fs_util = require "obsidian.util.fs"
local attachment = require "obsidian.attachment"
local link = require "obsidian.link"

local M = {}

---@param target string?
---@return boolean
local function is_external_target(target)
  return target == nil or target == "" or target:match "^%a[%w+.-]*:" ~= nil
end

---@param target string
---@return string
local function normalize_link_target(target)
  target = vim.uri_decode(target):gsub("\\", "/")
  while vim.startswith(target, "./") do
    target = target:sub(3)
  end
  return (target:gsub("^/+", ""))
end

---@param path string
---@param lookup table<string, boolean>
local function add_lookup_path(path, lookup)
  local cache = require "obsidian.cache"
  local path_no_ext = path:gsub("%.md$", "")
  local rel_path = cache.notes.rel_path(path)
  local rel_path_no_ext = rel_path:gsub("%.md$", "")
  local basename = vim.fn.fnamemodify(path, ":t")
  for _, key in ipairs {
    path,
    path_no_ext,
    rel_path,
    rel_path_no_ext,
    basename,
    vim.fn.fnamemodify(path, ":t:r"),
  } do
    lookup[key:lower()] = true
  end
end

---@param target string
---@param lookup table<string, boolean>
---@param source_path string
---@return boolean
local function target_exists(target, lookup, source_path)
  local decoded = vim.uri_decode(target):gsub("\\", "/")
  local candidates
  if vim.startswith(decoded, "./") or vim.startswith(decoded, "../") then
    local absolute = vim.fs.normalize(vim.fs.joinpath(vim.fs.dirname(source_path), decoded))
    local absolute_no_ext = absolute:gsub("%.md$", "")
    candidates = { absolute, absolute_no_ext, absolute .. ".md" }
  else
    local normalized = normalize_link_target(target)
    local normalized_no_ext = normalized:gsub("%.md$", "")
    candidates = { normalized, normalized_no_ext, normalized .. ".md" }
  end

  for _, key in ipairs(candidates) do
    if lookup[key:lower()] then
      return true
    end
  end
  return false
end

---@param target string
---@param source_path string
---@param target_path string
---@param is_attachment boolean
---@return string
local function missing_candidate_key(target, source_path, target_path, is_attachment)
  if is_attachment then
    return target_path:lower()
  end

  local decoded = vim.uri_decode(target):gsub("\\", "/")
  if vim.startswith(decoded, "./") or vim.startswith(decoded, "../") then
    return vim.fs.normalize(vim.fs.joinpath(vim.fs.dirname(source_path), decoded)):lower()
  end
  return normalize_link_target(decoded):lower()
end

---Read file entries from the ready vault index.
---@param dir string
---@param opts obsidian.search.FindFilesOpts
---@return vim.quickfix.entry[]
M.find_files = function(dir, opts)
  local cache = require "obsidian.cache"
  local show_existing_only = opts.show_existing_only ~= false
  local show_attachments = opts.show_attachments == true
  local query = opts.query and vim.trim(opts.query) or nil
  if query == "" then
    query = nil
  end
  local query_lower = query and string.lower(query) or nil

  ---@type vim.quickfix.entry[]
  local candidates = {}
  local notes = cache.notes.all()
  local attachments = (show_attachments or not show_existing_only) and cache.attachments.all() or {}

  ---@param text string
  ---@param path string
  ---@param data obsidian.search.FileData
  ---@return vim.quickfix.entry?
  local function add_entry(text, path, data)
    if query_lower and not string.find(string.lower(text), query_lower, 1, true) then
      return
    end
    local entry = { text = text, filename = path, user_data = data }
    candidates[#candidates + 1] = entry
    return entry
  end

  for path, note in pairs(notes) do
    if fs_util.is_subpath(path, dir) then
      local rel_path = cache.notes.rel_path(path):gsub("%.md$", "")
      add_entry(rel_path, path, { attachment = false, missing = false })
      for _, alias in ipairs(note.aliases or {}) do
        add_entry(rel_path .. " | " .. alias, path, { attachment = false, missing = false, alias = alias })
      end
    end
  end

  if show_attachments then
    for path in pairs(attachments) do
      if fs_util.is_subpath(path, dir) then
        add_entry(cache.attachments.rel_path(path), path, { attachment = true, missing = false })
      end
    end
  end

  if not show_existing_only then
    local lookup = {}
    for path, note in pairs(notes) do
      add_lookup_path(path, lookup)
      for _, alias in ipairs(note.aliases or {}) do
        lookup[alias:lower()] = true
      end
    end
    for path in pairs(attachments) do
      add_lookup_path(path, lookup)
    end

    ---@type table<string, vim.quickfix.entry>
    local missing_candidates = {}
    for path, note in pairs(notes) do
      for _, outgoing in ipairs(note.links_out or {}) do
        local target = outgoing.target
        if not is_external_target(target) and not target_exists(target, lookup, path) then
          local missing_is_attachment = attachment.is_attachment_path(target:lower())
          if show_attachments or not missing_is_attachment then
            local target_path = link.missing_link_path(target, path)
            if target_path and fs_util.is_subpath(target_path, dir) then
              local missing_key = missing_candidate_key(target, path, target_path, missing_is_attachment)
              ---@type obsidian.api.NoteCreationReference
              local reference = {
                filename = path,
                lnum = outgoing.line or 1,
                col = outgoing.col or 1,
                raw = outgoing.raw or target,
              }
              local candidate = missing_candidates[missing_key]
              if candidate then
                local references = candidate.user_data.references
                references[#references + 1] = reference
              else
                local added = add_entry(normalize_link_target(target), target_path, {
                  attachment = missing_is_attachment,
                  missing = true,
                  references = { reference },
                  target = vim.uri_decode(target):gsub("\\", "/"),
                })
                if added then
                  missing_candidates[missing_key] = added
                end
              end
            end
          end
        end
      end
    end
  end

  return candidates
end

return M
