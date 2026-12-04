local types = require "obsidian.frontmatter.types"
local date = require "obsidian.frontmatter.date"
local M = {}

local function target()
  local buf = vim.api.nvim_get_current_buf()
  if not vim.bo[buf].modifiable or vim.bo[buf].readonly then
    return
  end
  local pos = vim.api.nvim_win_get_cursor(0)
  local row, col = pos[1] - 1, pos[2]
  local field, _, kind = types.at(buf, row)
  if (kind ~= "checkbox" and kind ~= "date") or not field.scalar then
    return
  end
  local line = vim.api.nvim_get_current_line()
  local first, last = field.scalar.start_col, field.scalar.end_col
  -- Target the key or scalar, not a trailing YAML comment.
  if col >= last and line:sub(last + 1, col + 1):find("#", 1, true) then
    return
  end
  local prefix, suffix = "", ""
  if first == last then
    first = first + #(line:sub(first + 1):match "^%s*")
    last = first
    if first == field.colon + 1 then
      prefix = " "
    end
    if first < #line then
      suffix = " "
    end
  elseif kind == "date" and type(field.value) == "string" then
    if line:sub(first + 1, last):match [[^(["']).*%1$]] then
      first, last = first + 1, last - 1
    end
    if line:sub(first + 1, last) ~= field.value then
      return
    end
  elseif field.value ~= vim.NIL and (kind ~= "checkbox" or type(field.value) ~= "boolean") then
    return
  end
  return {
    buf = buf,
    row = row,
    first = first,
    last = last,
    prefix = prefix,
    suffix = suffix,
    kind = kind,
    key = field.key,
    value = field.value,
  }
end

function M.available()
  return target() ~= nil
end

--- Called by the command returned from the expression mapping, outside textlock.
function M.apply()
  local t = target()
  if not t then
    return
  end
  local tick = vim.api.nvim_buf_get_changedtick(t.buf)
  local function replace(value)
    if
      not vim.api.nvim_buf_is_loaded(t.buf)
      or vim.api.nvim_buf_get_changedtick(t.buf) ~= tick
      or not vim.bo[t.buf].modifiable
      or vim.bo[t.buf].readonly
      or value == t.value
    then
      return
    end
    vim.api.nvim_buf_set_text(t.buf, t.row, t.first, t.row, t.last, { t.prefix .. value .. t.suffix })
  end
  if t.kind == "checkbox" then
    replace(t.value == true and "false" or "true")
  else
    require("obsidian.resolvers").resolve("date", {
      intent = "set_property",
      bufnr = t.buf,
      key = t.key,
      default_timestamp = date.timestamp(t.value),
    }, function(result, err)
      if not err and result and type(result.timestamp) == "number" then
        replace(os.date("%Y-%m-%d", result.timestamp))
      end
    end)
  end
end

return M
