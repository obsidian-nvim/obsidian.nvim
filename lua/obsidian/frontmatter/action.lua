local types = require "obsidian.frontmatter.types"
local date = require "obsidian.frontmatter.date"
local M = {}
local value_types = { checkbox = "boolean", date = "string" }

local function editable(buf)
  return vim.bo[buf].modifiable and not vim.bo[buf].readonly
end

local function target(buf)
  if not editable(buf) then
    return
  end
  local pos = vim.api.nvim_win_get_cursor(0)
  local field = types.scalar_at(buf, pos[1] - 1)
  if not field or not field.scalar then
    return
  end
  local expected = value_types[field.type]
  if not expected or (field.value ~= vim.NIL and type(field.value) ~= expected) then
    return
  end
  -- The key and value are actionable, a trailing YAML comment is not.
  local last = field.scalar.end_col
  if pos[2] >= last and vim.api.nvim_get_current_line():sub(last + 1, pos[2] + 1):find("#", 1, true) then
    return
  end
  return field
end

function M.available()
  return target(0) ~= nil
end

--- Called by the command returned from the expression mapping, outside textlock.
function M.apply()
  local buf = vim.api.nvim_get_current_buf()
  local field = target(buf)
  if not field or not field.scalar then
    return
  end
  local tick = vim.api.nvim_buf_get_changedtick(buf)
  local function replace(value)
    if not vim.api.nvim_buf_is_loaded(buf) or vim.api.nvim_buf_get_changedtick(buf) ~= tick or not editable(buf) then
      return
    end
    local first, last = field.scalar.start_col, field.scalar.end_col
    if first == last and field.value == vim.NIL then
      -- An implicit null has a zero-width range immediately after the colon.
      local line = vim.api.nvim_buf_get_lines(buf, field.row, field.row + 1, false)[1] or ""
      first = first + #(line:sub(first + 1):match "^%s*")
      last = first
      value = (first == field.colon + 1 and " " or "") .. value .. (first < #line and " " or "")
    end
    vim.api.nvim_buf_set_text(buf, field.row, first, field.row, last, { value })
  end
  if field.type == "checkbox" then
    replace(tostring(field.value ~= true))
    return
  end
  require("obsidian.resolvers").resolve("date", {
    intent = "set_property",
    bufnr = buf,
    key = field.key,
    default_timestamp = date.timestamp(field.value),
  }, function(result, err)
    if not err and result and type(result.timestamp) == "number" then
      local value = os.date("%Y-%m-%d", result.timestamp)
      if value ~= field.value then
        replace(value)
      end
    end
  end)
end

return M
