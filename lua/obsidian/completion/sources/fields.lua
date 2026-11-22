local BufferDocument = require "obsidian.document"
local properties = require "obsidian.properties"

local M = {}

-- Stay within plain, column-zero property names. In particular, don't claim a
-- list item, an indented block scalar, a comment, or a quoted/flow expression.
local function plain_key(text)
  return text:match "^[%w_()/\128-\255][%w_()/%. \128-\255%-]*$" ~= nil
end

-- An existing mapping separator is not part of the edit (nor is its value).
local function split_field(line)
  local key, rest = line:match "^(.-)[ \t]*:(.*)$"
  if key and (rest == "" or rest:match "^%s") then
    return key, true
  end
  return line, false
end

---@param callback fun(result: lsp.CompletionList)
---@param request obsidian.completion.Request
function M.process_completion(callback, request)
  local document = BufferDocument.get(request.bufnr)
  local body = document.frontmatter and document.frontmatter.body_range
  local key, has_colon = split_field(request.cursor_before_line .. request.cursor_after_line)
  if
    not body
    or request.line < body.start_row
    or request.line >= body.end_row
    or request.character > #key
    or (key ~= "" and not plain_key(key))
  then
    callback { items = {}, isIncomplete = false }
    return
  end

  -- Read sibling keys from the live document, even when the partial field
  -- makes the YAML unparseable or there are unsaved keys below the cursor.
  local used = {}
  for row = body.start_row, body.end_row - 1 do
    if row ~= request.line then
      local sibling, mapping = split_field(document.lines[row + 1])
      if mapping then
        used[sibling:match [[^"(.*)"$]] or sibling:match "^'(.*)'$" or sibling] = true
      end
    end
  end

  local dir = require("obsidian.api").resolve_workspace_dir(vim.api.nvim_buf_get_name(request.bufnr))
  properties.fields(dir, function(fields)
    local items = {}
    local function offer(name)
      if used[name] or not plain_key(name) then
        return
      end
      used[name] = true
      items[#items + 1] = {
        label = name,
        kind = vim.lsp.protocol.CompletionItemKind.Property,
        textEdit = {
          newText = has_colon and name or name .. ": ",
          range = {
            start = { line = request.line, character = 0 },
            ["end"] = { line = request.line, character = #key },
          },
        },
      }
    end
    for _, field in ipairs(fields) do
      offer(field.name)
    end
    for _, name in ipairs { "aliases", "cssclasses", "id", "tags" } do
      offer(name)
    end
    callback { items = items, isIncomplete = false }
  end)
end

return M
