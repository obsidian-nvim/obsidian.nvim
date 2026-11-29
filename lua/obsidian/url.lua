local Range = require "obsidian.range"

local M = {}

---@class obsidian.url.Match
---@field url string
---@field bufnr integer
---@field range obsidian.Range
---@field text string Original text covered by the range.

--- Return a single HTTP(S) URL with surrounding whitespace removed.
---@param text string?
---@return string?
M.bare = function(text)
  return text and vim.trim(text):match "^https?://%S+$"
end

---@param target string
---@param title string
---@return string
M.format_markdown_link = function(target, title)
  local label = title:gsub("[\\%[%]]", "\\%0")
  local destination = target:gsub("[\\()]", "\\%0")
  return ("[%s](%s)"):format(label, destination)
end

---@param s string
---@return string
local function percent_decode(s)
  local ok, decoded = pcall(vim.uri_decode, s)
  return ok and decoded or s
end

---@param s string
---@return string
local function title_case_if_slug(s)
  if s:find "%u" then
    return s
  end
  return (s:gsub("(%a)([%w']*)", function(first, rest)
    return first:upper() .. rest
  end))
end

---@param url string
---@return string
M.fallback_title_from_url = function(url)
  local host = url:match "^https?://([^/%?#]+)" or url
  local path = url:match "^https?://[^/%?#]+([^%?#]*)" or ""
  local last

  for segment in path:gmatch "[^/]+" do
    if segment ~= "" then
      last = segment
    end
  end

  if last and last ~= "" then
    last = percent_decode(last:gsub("+", " "))
    last = last:gsub("%.html?$", "")
    last = last:gsub("[-_%.]+", " ")
    last = vim.trim(last:gsub("%s+", " "))
    if last ~= "" then
      return title_case_if_slug(last)
    end
  end

  host = percent_decode(host):gsub("^www%.", "")
  return host ~= "" and host or url
end

---@param raw string
---@return string
local function trim_url(raw)
  local url = raw:gsub("[>%]%}%.,;:!?]+$", "")
  while url:sub(-1) == ")" do
    local opens = select(2, url:gsub("%(", ""))
    local closes = select(2, url:gsub("%)", ""))
    if closes <= opens then
      break
    end
    url = url:sub(1, -2)
  end
  return url
end

--- Find a remote Markdown link, autolink, or bare URL at a buffer position.
---@param bufnr? integer
---@param position? lsp.Position UTF-8 coordinates; defaults to the active cursor.
---@return obsidian.url.Match?
M.at_cursor = function(bufnr, position)
  if not bufnr or bufnr == 0 then
    bufnr = vim.api.nvim_get_current_buf()
  end
  if not vim.api.nvim_buf_is_loaded(bufnr) then
    return nil
  end
  if not position then
    local row, col = unpack(vim.api.nvim_win_get_cursor(0))
    position = { line = row - 1, character = col }
  end

  local _, _, _, ref = require("obsidian.api").cursor_link(bufnr, position)
  if ref then
    local target = M.bare(ref.target)
    if target and not ref.embed and (ref.kind == "markdown" or ref.kind == "autolink") then
      return { url = target, bufnr = bufnr, range = ref.range, text = ref.raw }
    end
    return nil
  end

  -- The shared reference parser does not recognize unbracketed URLs.
  local row, col = position.line, position.character
  local line = vim.api.nvim_buf_get_lines(bufnr, row, row + 1, false)[1] or ""
  for start, raw in line:gmatch "()(https?://[^%s<>'\"]+)" do
    local target = trim_url(raw)
    local first = assert(tonumber(start)) - 1
    local last = first + #target
    if first <= col and col < last then
      local range = Range.new(row, first, row, last)
      local document = require("obsidian.document").get(bufnr)
      if not document:intersects(range, require("obsidian.parse.document").INLINE_EXCLUSIONS) then
        return { url = target, bufnr = bufnr, range = range, text = target }
      end
    end
  end
end

return M
