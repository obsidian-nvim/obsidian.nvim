--- Resolve Obsidian date properties to daily notes. Property types are vault-wide,
--- stored separately from the YAML values in .obsidian/types.json.
local api = require "obsidian.api"
local BufferDocument = require "obsidian.document"

local M = {}

---@param dir string|obsidian.Path
---@return table<string, string>
local function property_types(dir)
  local file = io.open(vim.fs.joinpath(tostring(dir), ".obsidian", "types.json"), "r")
  if not file then
    return {}
  end
  local contents = file:read "*a"
  file:close()
  local ok, config = pcall(vim.json.decode, contents)
  if not ok or type(config) ~= "table" or type(config.types) ~= "table" then
    return {}
  end
  return config.types
end

---@param value string
---@return integer?
local function date_timestamp(value)
  local year, month, day = value:match "^(%d%d%d%d)%-(%d%d)%-(%d%d)$"
  if not year then
    return nil
  end
  -- Noon avoids midnight transitions around daylight-saving changes. os.time
  -- normalizes impossible dates, so check the round trip before using it.
  local year_num = math.floor(tonumber(year) or 0)
  local month_num = math.floor(tonumber(month) or 0)
  local day_num = math.floor(tonumber(day) or 0)
  local ok, timestamp = pcall(os.time, { year = year_num, month = month_num, day = day_num, hour = 12 })
  if not ok or not timestamp or os.date("%Y-%m-%d", timestamp) ~= value then
    return nil
  end
  return timestamp
end

--- Find a typed date value under the cursor in the current buffer snapshot.
---@param bufnr integer
---@param position lsp.Position
---@return integer? timestamp
---@return string? vault_dir
M.at_cursor = function(bufnr, position)
  local frontmatter = BufferDocument.get(bufnr).frontmatter
  if
    not frontmatter
    or frontmatter.termination ~= "delimiter"
    or position.line <= frontmatter.range.start_row
    or position.line >= frontmatter.range.end_row
  then
    return nil
  end
  local path = vim.api.nvim_buf_get_name(bufnr)
  local workspace = api.find_workspace(path)
  if not workspace or not api.path_is_note(path, workspace) then
    return nil
  end
  local dir = tostring(api.resolve_workspace_dir(path))
  local types = property_types(dir)
  local note = api.current_note(bufnr)
  if not note or not note.frontmatter_end_line then
    return nil
  end
  local line = vim.api.nvim_buf_get_lines(bufnr, position.line, position.line + 1, false)[1] or ""
  for _, element in ipairs(note.frontmatter_elements or {}) do
    local range = element.range
    if
      #element.path == 1
      and types[element.path[1]] == "date"
      and type(element.value) == "string"
      and range.start_row == position.line
      and range.end_row == position.line
    then
      local start_col, end_col = range.start_col, range.end_col
      local source = line:sub(start_col + 1, end_col)
      local quote = source:sub(1, 1)
      if (quote == '"' or quote == "'") and source:sub(-1) == quote then
        start_col = start_col + 1
        end_col = end_col - 1
        source = source:sub(2, -2)
      end
      if start_col <= position.character and position.character < end_col and source == element.value then
        local timestamp = date_timestamp(element.value)
        if timestamp then
          return timestamp, dir
        end
      end
    end
  end
end

return M
