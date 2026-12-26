local completion = require "obsidian.completion.tags"
local properties = require "obsidian.completion.properties"
local Range = require "obsidian.range"
local search = require "obsidian.search"
local tag = require "obsidian.tag"
local Workspace = require "obsidian.workspace"

local M = {}

---@param callback fun(resp: lsp.CompletionList)
---@param request obsidian.completion.Request
---@param target? obsidian.completion.PropertyTarget YAML value supplied by property completion.
function M.process_completion(callback, request, target)
  local term, used = "", {}
  local range
  if target then
    range = target.range
    -- The property parser also sees siblings in unfinished inline lists.
    for value in pairs(target.used) do
      used[tag.normalize(tostring(value))] = true
    end
  else
    local ok, prefix = completion.can_complete(request)
    if not ok or not prefix or #prefix < Obsidian.opts.completion.min_chars then
      callback { isIncomplete = true, items = {} }
      return
    end
    term = prefix
    range = Range.new(request.line, request.character - #term - 1, request.line, request.character)
  end

  local edit_range = Range.to_lsp(range, "utf-8")
  local path = vim.api.nvim_buf_get_name(request.bufnr)
  search.find_tags_async(term, function(locations)
    local tags = {}
    for _, loc in ipairs(locations) do
      local key = tag.normalize(loc.tag)
      if target and tostring(loc.path) == path then
        -- The tag index includes unsaved body tags and the prefix being edited.
        if not Range.contains_range(target.range, loc.range) then
          used[key] = true
        end
      elseif not used[key] then
        local item = tags[key] or { name = loc.tag, count = 0 }
        item.count = item.count + 1
        tags[key] = item
      end
    end

    local items = {}
    for key, item in pairs(tags) do
      if not used[key] then
        local name, count = item.name, item.count
        local label = target and name or "#" .. name
        items[#items + 1] = {
          sortText = name,
          filterText = label,
          label = "Tag: " .. label,
          kind = vim.lsp.protocol.CompletionItemKind.Keyword,
          documentation = {
            kind = "markdown",
            value = string.format("`#%s` — %d occurrence%s", name, count, count == 1 and "" or "s"),
          },
          textEdit = {
            newText = target and properties.insert_text(target, name) or label,
            range = edit_range,
          },
        }
      end
    end
    callback { isIncomplete = target == nil, items = items }
  end, { dir = Workspace.dir(path), match = "prefix" })
end

return M
