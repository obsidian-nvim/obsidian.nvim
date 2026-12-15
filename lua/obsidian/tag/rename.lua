local tag = require "obsidian.tag"
local yaml = require "obsidian.yaml"

local M = {}

--- Keep the original suffix when replacing a case-insensitive tag prefix.
---@param value string
---@param old string normalized old tag
---@param new_name string
---@return string?
local function renamed(value, old, new_name)
  if not tag.matches(value, old, "subtree") then
    return nil
  end
  local segments = 1 + select(2, old:gsub("/", ""))
  local pos = 1
  for _ = 1, segments do
    local slash = value:find("/", pos, true)
    if not slash then
      return new_name
    end
    pos = slash + 1
  end
  return new_name .. value:sub(pos - 1)
end

---@class obsidian.tag.rename.Item
---@field element obsidian.yaml.Element
---@field value string
---@field replacement string?
---@field remove boolean?

--- Find the innermost flow sequence containing a scalar, recording its commas.
---@param line string
---@param col integer 0-based scalar start
---@return { first: integer, last: integer, commas: integer[] }?
local function enclosing_sequence(line, col)
  local stack = {}
  local quote, i = nil, 1
  while i <= #line do
    local c = line:sub(i, i)
    if quote then
      if quote == '"' and c == "\\" then
        i = i + 1
      elseif c == quote then
        if quote == "'" and line:sub(i + 1, i + 1) == "'" then
          i = i + 1
        else
          quote = nil
        end
      end
    elseif (c == '"' or c == "'") and (i == 1 or line:sub(i - 1, i - 1):match "[%s%[%{,:]") then
      quote = c
    elseif c == "[" or c == "{" then
      stack[#stack + 1] = { kind = c, first = i, commas = {} }
    elseif c == "," then
      local top = stack[#stack]
      if top and top.kind == "[" then
        top.commas[#top.commas + 1] = i
      end
    elseif c == "]" or c == "}" then
      local top = table.remove(stack)
      if not top or (c == "]" and top.kind ~= "[") or (c == "}" and top.kind ~= "{") then
        return nil
      end
      if top.kind == "[" and top.first <= col + 1 and col + 1 < i then
        return { first = top.first, last = i, commas = top.commas }
      end
    end
    i = i + 1
  end
  return nil
end

---@param item obsidian.tag.rename.Item
---@param line string
---@return string
local function scalar_text(item, line)
  local range = item.element.range
  local original = line:sub(range.start_col + 1, range.end_col)
  local value = item.replacement --[[@as string]]
  if type(item.element.value) == "string" and vim.startswith(item.element.value, "#") then
    value = "#" .. value
  end
  local quote = original:sub(1, 1)
  if quote == '"' or quote == "'" then
    return quote .. value .. quote
  end
  return yaml.dumps(value)
end

---@param line string
---@param items obsidian.tag.rename.Item[]
---@param seq { first: integer, last: integer, commas: integer[] }
---@return string
local function rewrite_sequence(line, items, seq)
  ---@type integer[]
  local cuts = { seq.first }
  vim.list_extend(cuts, seq.commas)
  cuts[#cuts + 1] = seq.last
  local result = {}
  for idx = 1, #cuts - 1 do
    local first = assert(cuts[idx], "missing sequence boundary") + 1
    local last = assert(cuts[idx + 1], "missing sequence boundary") - 1
    local remove = false
    local replacements = {}
    for _, item in ipairs(items) do
      local r = item.element.range
      if r.start_col + 1 >= first and r.end_col <= last then
        if item.remove then
          remove = true
        elseif item.replacement then
          replacements[#replacements + 1] = item
        end
      end
    end
    if not remove then
      local text = line:sub(first, last)
      table.sort(replacements, function(a, b)
        return a.element.range.start_col > b.element.range.start_col
      end)
      for _, item in ipairs(replacements) do
        local r = item.element.range
        local start = r.start_col + 1 - first
        local finish = r.end_col - first + 1
        ---@cast finish integer
        text = text:sub(1, start) .. scalar_text(item, line) .. text:sub(finish + 1)
      end
      result[#result + 1] = text
    end
  end
  return line:sub(1, seq.first) .. table.concat(result, ",") .. line:sub(seq.last)
end

---@param edits lsp.TextEdit[]
---@param row integer
---@param start_col integer
---@param end_row integer
---@param end_col integer
---@param text string
local function add_edit(edits, row, start_col, end_row, end_col, text)
  edits[#edits + 1] = {
    range = { start = { line = row, character = start_col }, ["end"] = { line = end_row, character = end_col } },
    newText = text,
  }
end

--- Build lossless source edits. Fail instead of producing an unsafe YAML edit.
---@param note obsidian.Note
---@param old string normalized old tag
---@param new_name string
---@return lsp.TextEdit[]? edits
---@return string? err
M.build_edits = function(note, old, new_name)
  local lines = note.raw_contents or note.contents
  local edits = {}
  local document = note:parsed_document()
  local occurrences = tag.extract(lines, { document = document, frontmatter_elements = note.frontmatter_elements })
  for _, occurrence in ipairs(occurrences) do
    if occurrence.source == "inline" then
      local replacement = renamed(occurrence.tag, old, new_name)
      if replacement then
        local r = occurrence.range
        add_edit(edits, r.start_row, r.start_col + 1, r.end_row, r.end_col, replacement)
      end
    end
  end

  local items, groups = {}, {}
  for _, element in ipairs(note.frontmatter_elements or {}) do
    local path, range = element.path, element.range
    if
      path[1] == "tags"
      and (#path == 1 or (#path == 2 and type(path[2]) == "number"))
      and range.start_row == range.end_row
      and (type(element.value) == "string" or type(element.value) == "number")
    then
      local value = tostring(element.value):gsub("^#", "")
      if value ~= "" then
        local item = { element = element, value = value, replacement = renamed(value, old, new_name) }
        local identity = tag.normalize(item.replacement or value)
        groups[identity] = groups[identity] or {}
        groups[identity][#groups[identity] + 1] = item
        items[#items + 1] = item
      end
    end
  end

  -- Prefer an existing destination over a renamed item. Only deduplicate
  -- identities affected by this rename; leave unrelated duplicates alone.
  for _, group in pairs(groups) do
    local affected, winner = false, nil
    for _, item in ipairs(group) do
      affected = affected or item.replacement ~= nil
      if not item.replacement and not winner then
        winner = item
      end
    end
    winner = winner or group[1]
    if affected then
      for _, item in ipairs(group) do
        item.remove = item ~= winner
      end
    end
  end

  local rows = {}
  for _, item in ipairs(items) do
    if item.remove or item.replacement then
      local row = item.element.range.start_row
      rows[row] = rows[row] or {}
      rows[row][#rows[row] + 1] = item
    end
  end
  for row, row_items in pairs(rows) do
    local line = lines[row + 1]
    if not line then
      return nil, "Missing YAML tag source line"
    end
    local item = row_items[1]
    local range = item.element.range
    local seq = enclosing_sequence(line, range.start_col)
    if seq then
      local text = rewrite_sequence(line, row_items, seq)
      add_edit(edits, row, 0, row, #line, text)
    elseif #row_items ~= 1 then
      return nil, "Cannot safely edit tags on this YAML line"
    elseif item.remove then
      local indent = line:sub(1, range.start_col):match "^(%s*)%-%s*$"
      local trailing = line:sub(range.end_col + 1)
      if not indent or not trailing:match "^%s*#" and not trailing:match "^%s*$" then
        return nil, "Cannot safely remove this YAML tag"
      elseif trailing:match "^%s*#" then
        add_edit(edits, row, 0, row, #line, indent .. vim.trim(trailing))
      else
        add_edit(edits, row, 0, row + 1, 0, "")
      end
    else
      add_edit(edits, row, range.start_col, row, range.end_col, scalar_text(item, line))
    end
  end
  return edits
end

return M
