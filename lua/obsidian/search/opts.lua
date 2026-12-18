---@alias obsidian.SearchOpts obsidian.search.Policy
---@alias obsidian.search.SearchOpts obsidian.search.RunOpts

--- Workspace-level search preferences.
---@class obsidian.search.Policy
---
---@field sort boolean|?
---@field include_templates boolean|?
---@field ignore_case boolean|?

--- Concrete flags passed to the file finder or ripgrep.
---@class obsidian.search.RunOpts
---
---@field sort_by obsidian.config.SortBy|false|?
---@field sort_reversed boolean|?
---@field fixed_strings boolean|?
---@field ignore_case boolean|?
---@field smart_case boolean|?
---@field exclude string[]|? paths to exclude
---@field max_count_per_file integer|?
---@field escape_path boolean|?
---@field include_non_markdown boolean|?

local M = {}

local as_tbl = function(self)
  local fields = {}
  for k, v in pairs(self) do
    if not vim.startswith(k, "__") then
      fields[k] = v
    end
  end
  return fields
end

---@param one obsidian.search.RunOpts|table
---@param other obsidian.search.RunOpts|table
---@return obsidian.search.RunOpts
local merge = function(one, other)
  return vim.tbl_extend("force", as_tbl(one), as_tbl(other))
end

M._merge = merge

---@param opts obsidian.search.RunOpts
---@param path string
local add_exclude = function(opts, path)
  if opts.exclude == nil then
    opts.exclude = {}
  end
  opts.exclude[#opts.exclude + 1] = path
end

local search_defaults = {
  sort = true,
  include_templates = false,
  ignore_case = false,
}

---@param opts obsidian.search.Policy?
---@param additional_opts obsidian.search.RunOpts?
---@param config obsidian.config.Internal?
---
---@return obsidian.search.RunOpts
---
M._prepare = function(opts, additional_opts, config)
  opts = opts or search_defaults
  config = config or Obsidian.opts

  local search_opts = {}

  if opts.sort ~= false then
    search_opts.sort_by = config.search.sort_by
    search_opts.sort_reversed = config.search.sort_reversed
  end

  if not opts.include_templates and config.templates ~= nil and config.templates.folder ~= nil then
    add_exclude(search_opts, tostring(config.templates.folder))
  end

  for _, pattern in ipairs(config.file and config.file.ignore_filters or {}) do
    add_exclude(search_opts, pattern)
  end

  if opts.ignore_case then
    search_opts.ignore_case = true
  end

  if additional_opts ~= nil then
    search_opts = merge(search_opts, additional_opts)
  end

  return search_opts
end

return M
