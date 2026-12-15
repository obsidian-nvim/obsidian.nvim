local Document = require "obsidian.parse.document"
local Range = require "obsidian.range"
local parse_tags = require "obsidian.parse.tags"
local yaml = require "obsidian.yaml"

local M = {}

---@alias obsidian.TagOccurrence obsidian.tag.Occurrence
---@class obsidian.tag.Occurrence
---@field tag string Tag text without a leading `#`.
---@field raw string Matched source text; inline tags include `#`, while YAML quotes are excluded.
---@field source "inline"|"frontmatter"
---@field text string Original source line.
---@field range obsidian.Range Range of the tag name (or `#tag` for inline tags).

---Return the canonical identity of a tag.
---@param text string
---@return string
M.normalize = function(text)
  if vim.startswith(text, "#") then
    text = text:sub(2)
  end
  return vim.fn.tolower(text)
end

---Match a tag against a query.
---@param tag string
---@param query string
---@param mode? "exact"|"subtree"|"prefix"
---@return boolean
M.matches = function(tag, query, mode)
  tag = M.normalize(tag)
  query = M.normalize(query)
  mode = mode or "prefix"

  if query == "" then
    return true
  elseif mode == "exact" then
    return tag == query
  elseif mode == "subtree" then
    return tag == query or vim.startswith(tag, query .. "/")
  elseif mode == "prefix" then
    return vim.startswith(tag, query)
  else
    error("invalid tag matching mode: " .. tostring(mode))
  end
end

---Adapt a single-line YAML scalar's lexical extent to the tag-name extent.
---Keep source bytes (including escapes) separate from the decoded tag value.
---@param lines string[]
---@param element obsidian.yaml.Element
---@return obsidian.tag.Occurrence?
local function frontmatter_tag(lines, element)
  local path, range = element.path, element.range
  if path[1] ~= "tags" or not (#path == 1 or (#path == 2 and type(path[2]) == "number")) then
    return nil
  end
  if range.start_row ~= range.end_row or (type(element.value) ~= "string" and type(element.value) ~= "number") then
    return nil
  end

  local tag = tostring(element.value)
  local line = lines[range.start_row + 1] or ""
  local start_col, end_col = range.start_col, range.end_col
  local source = line:sub(start_col + 1, end_col)
  local quote = source:sub(1, 1)
  if (quote == [["]] or quote == [[']]) and source:sub(-1) == quote then
    start_col = start_col + 1
    end_col = end_col - 1
  end
  if vim.startswith(tag, "#") then
    tag = tag:sub(2)
    start_col = start_col + 1
  end
  if tag == "" or start_col >= end_col then
    return nil
  end
  ---@cast start_col integer
  ---@cast end_col integer
  return {
    tag = tag,
    raw = line:sub(start_col + 1, end_col),
    source = "frontmatter",
    text = line,
    range = Range.new(range.start_row, start_col, range.end_row, end_col),
  }
end

---@param lines string[]
---@param last_line integer 1-based closing frontmatter boundary.
---@param out obsidian.tag.Occurrence[]
---@param elements obsidian.yaml.Element[]? Already parsed from the same snapshot, in document coordinates.
local function extract_frontmatter_tags(lines, last_line, out, elements)
  if elements == nil then
    local body = vim.list_slice(lines, 2, last_line - 1)
    local ok, _, _, parsed = pcall(yaml.loads, body, { base_row = 1 })
    if not ok then
      return
    end
    elements = parsed
  end
  for _, element in ipairs(elements) do
    local occurrence = frontmatter_tag(lines, element)
    if occurrence then
      out[#out + 1] = occurrence
    end
  end
end

---Extract source-aware tag occurrences from Markdown lines.
---@param lines string[]
---@param opts? { frontmatter_end_line: integer?, frontmatter_elements: obsidian.yaml.Element[]?, document: obsidian.parse.Document? }
---@return obsidian.tag.Occurrence[]
M.extract = function(lines, opts)
  opts = opts or {}
  local out = {}
  local document = opts.document or Document.parse(lines)
  local replaceable_frontmatter = document:replaceable_frontmatter_range()
  local frontmatter_end = opts.frontmatter_end_line or (replaceable_frontmatter and replaceable_frontmatter.end_row)

  if frontmatter_end then
    extract_frontmatter_tags(lines, frontmatter_end, out, opts.frontmatter_elements)
  end

  local first_body_line = (opts.frontmatter_end_line or document:body_start_row()) + 1

  for i = first_body_line, #lines do
    local line = lines[i] or ""
    for _, match in ipairs(parse_tags.extract(line, { row = i - 1, lexical = true })) do
      if not document:intersects(match.range, Document.BODY_EXCLUSIONS) then
        out[#out + 1] = {
          tag = match.tag,
          raw = match.raw,
          source = "inline",
          text = line,
          range = match.range,
        }
      end
    end
  end

  table.sort(out, function(a, b)
    if a.range.start_row ~= b.range.start_row then
      return a.range.start_row < b.range.start_row
    end
    return a.range.start_col < b.range.start_col
  end)
  return out
end

---@class obsidian.tag.RenameOpts : obsidian.rename.Opts
---@field dir? string|obsidian.Path Vault directory searched. Defaults to the current workspace.

--- Rewrite a tag, and every tag below it (`a` also renames `a/b`), in the inline
--- text and the frontmatter of the whole vault. Renaming onto an existing tag
--- merges the two.
---@param old string Tag, with or without `#`.
---@param new_name string
---@param opts obsidian.tag.RenameOpts|obsidian.rename.Callback|?
---@param callback obsidian.rename.Callback|?
M.rename = function(old, new_name, opts, callback)
  local util = require "obsidian.util.rename"
  opts, callback = util.args(opts, callback)
  if not opts then
    return
  end
  old = M.normalize(old)
  local new_tag = (vim.trim(new_name):gsub("^#", ""))
  local parsed = parse_tags.extract("#" .. new_tag, { lexical = true })[1]
  if not parsed or parsed.tag ~= new_tag or new_tag:find("//", 1, true) or new_tag:match "/$" then
    return util.fail(('Invalid tag "%s": use letters, digits, "_", "-" and "/"'):format(new_tag), callback)
  end
  if new_tag == old then
    require("obsidian.log").info "Identical name"
    return util.finish(opts, callback, nil)
  end

  local dir = opts.dir or require("obsidian.api").resolve_workspace_dir()
  require("obsidian.search").find_tags_async(old, function(locations)
    ---@type obsidian.rename.FileEdits
    local file_edits = {}
    local seen = {}
    for _, location in ipairs(locations) do
      local path = util.path_key(location.path)
      if not seen[path] then
        seen[path] = true
        local edits, err = require("obsidian.tag.rename").build_edits(location.note, old, new_tag)
        if not edits then
          return util.fail(("Cannot rename tags in '%s': %s"):format(path, err), callback)
        end
        if #edits > 0 then
          file_edits[path] = edits
        end
      end
    end
    util.finish(opts, callback, util.to_workspace_edit(file_edits))
  end, { dir = dir, match = "subtree" })
end

return M
