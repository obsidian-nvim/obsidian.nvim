local completion = require "obsidian.completion.properties"
local properties = require "obsidian.properties"
local Range = require "obsidian.range"

local M = {}
local Kind = vim.lsp.protocol.CompletionItemKind

---@param target obsidian.completion.PropertyTarget
---@param catalog obsidian.properties.Catalog
---@return lsp.CompletionItem[]
local function items_for(target, catalog)
  local range = Range.to_lsp(target.range, "utf-8")
  local items = {}
  local function offer(value, count, value_type)
    local detail = count and string.format("%d note%s", count, count == 1 and "" or "s") or nil
    items[#items + 1] = {
      label = tostring(value),
      kind = target.key and Kind.Value or Kind.Property,
      detail = value_type and string.format("%s · %s", value_type, detail) or detail,
      textEdit = { newText = completion.insert_text(target, value), range = range },
    }
  end

  if target.key then
    for _, entry in ipairs(catalog.values(target.key)) do
      local value = entry.value
      local label = tostring(value)
      if not target.used[value] and label ~= "" and not label:find "[\r\n]" then
        offer(value, entry.count, type(value))
      end
    end
  else
    for _, entry in ipairs(catalog.keys()) do
      if not target.used[entry.name] and completion.plain_key(entry.name) then
        offer(entry.name, entry.count)
        target.used[entry.name] = true
      end
    end
    for _, name in ipairs { "aliases", "cssclasses", "id", "tags" } do
      if not target.used[name] then
        offer(name)
      end
    end
  end
  return items
end

---@param callback fun(result: lsp.CompletionList)
---@param request obsidian.completion.Request
---@param target obsidian.completion.PropertyTarget
function M.process_completion(callback, request, target)
  properties.load(function(catalog)
    callback { items = items_for(target, catalog), isIncomplete = false }
  end, { source_path = vim.api.nvim_buf_get_name(request.bufnr) })
end

return M
