local M = {}
local Document = require "obsidian.parse.document"
local Range = require "obsidian.range"
local footnote = require "obsidian.markdown.footnote"
local header = require "obsidian.parse.header"

---@alias obsidian.Slide obsidian.slides.Slide
---@class obsidian.slides.Slide
---@field title string: The title of the slide
---@field body string[]: The body of slide

local new_slide = function()
  return { title = "", body = {} }
end

---@param line string
---@return boolean
local function is_blank(line)
  return line:match "^%s*$" ~= nil
end

---@param line string
---@return boolean
local function is_footnotes_header(line)
  return line:match "^#+%s+[Ff]ootnotes%s*$" ~= nil
end

---@param lines string[]
---@param i integer
---@return boolean
local function is_blank_at(lines, i)
  local line = lines[i]
  return line ~= nil and is_blank(line)
end

---@param lines string[]
---@param i integer
---@return boolean
local function is_footnotes_header_at(lines, i)
  local line = lines[i]
  return line ~= nil and is_footnotes_header(line)
end

---@param lines string[]
---@param document obsidian.parse.Document
---@return string[] body_lines
---@return table<string, string> definitions
local function strip_trailing_footnotes(lines, document)
  local i = #lines
  while i > 0 and is_blank_at(lines, i) do
    i = i - 1
  end

  local defs = {}
  local found = false
  while i > 0 do
    local line = lines[i]
    if line == nil then
      break
    end

    local item = footnote._on_row(document, i - 1)[1]
    if item and item.role == "definition" then
      defs[item.id] = item.text
      found = true
      i = i - 1
    elseif is_blank(line) then
      i = i - 1
    else
      break
    end
  end

  if not found then
    return lines, defs
  end

  while i > 0 and is_blank_at(lines, i) do
    i = i - 1
  end

  if i > 0 and is_footnotes_header_at(lines, i) then
    i = i - 1
    ---@cast i integer
    while i > 0 and is_blank_at(lines, i) do
      i = i - 1
    end
  end

  if i > 0 and lines[i] == "---" then
    i = i - 1
  end

  local body_lines = {}
  for j = 1, i do
    body_lines[#body_lines + 1] = lines[j]
  end

  return body_lines, defs
end

-- Remove only lines before the first line with content (whitespace-only counts as empty).
local clean_slide = function(slide)
  local first = nil
  for i, line in ipairs(slide.body) do
    if line:match "%S" then
      first = i
      break
    end
  end

  if not first then
    slide.body = {}
    return slide
  end

  if first > 1 then
    local new_body = {}
    for i = first, #slide.body do
      new_body[#new_body + 1] = slide.body[i]
    end
    slide.body = new_body
  end

  return slide
end

---@param document obsidian.parse.Document
---@param row integer
---@param line string
---@return string?
local strip_comments = function(document, row, line)
  local ranges = document:ranges_on_row(row, Document.COMMENTS)
  for i = #ranges, 1, -1 do
    local range = ranges[i]
    line = line:sub(1, range.start_col) .. line:sub(range.end_col + 1)
  end
  line = line:gsub("%s*$", "")
  if #ranges > 0 and not line:find "%S" then
    return nil
  end
  return line
end

--- Takes a markdown document and parse them into a list of slides
---@param lines string[]: The lines in the buffer
---@return obsidian.slides.Slide[]
M.parse = function(lines)
  local document = Document.parse(lines)
  local defs
  lines, defs = strip_trailing_footnotes(lines, document)

  local slides = {}
  local current_slide = new_slide()
  local seen, definitions = {}, {}
  local function finish_slide()
    local slide = clean_slide(current_slide)
    if #definitions > 0 and #slide.body > 0 and not is_blank(slide.body[#slide.body]) then
      slide.body[#slide.body + 1] = ""
    end
    vim.list_extend(slide.body, definitions)
    slides[#slides + 1] = slide
    seen, definitions = {}, {}
  end

  for i, raw in ipairs(lines) do
    local row = i - 1
    local raw_range = Range.new(row, 0, row, #raw)
    if raw == "---" and not document:intersects(raw_range, Document.BODY_EXCLUSIONS) then
      finish_slide()
      current_slide = new_slide()
    else
      if next(defs) then
        for _, item in ipairs(footnote._on_row(document, row)) do
          local text = defs[item.id]
          if item.role == "reference" and text and not seen[item.id] then
            seen[item.id] = true
            definitions[#definitions + 1] = footnote.definition(item.id, text)
          end
        end
      end
      local line = strip_comments(document, row, raw)
      local heading_allowed = false
      local heading_col = raw:find("#", 1, true)
      while heading_col ~= nil do
        local marker = Range.new(row, heading_col - 1, row, heading_col)
        if not document:intersects(marker, Document.BODY_EXCLUSIONS) then
          heading_allowed = true
          break
        end
        heading_col = raw:find("#", heading_col + 1, true)
      end

      if line ~= nil then
        if current_slide.title == "" and heading_allowed and header.parse(line) then
          current_slide.title = line
        else
          current_slide.body[#current_slide.body + 1] = line
        end
      end
    end
  end

  finish_slide()
  return slides
end

return M
