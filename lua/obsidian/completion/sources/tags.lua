local completion = require "obsidian.completion.tags"
local BufferDocument = require "obsidian.document"
local Path = require "obsidian.path"
local search = require "obsidian.search"
local Workspace = require "obsidian.workspace"
local tag_module = require "obsidian.tag"

local M = {}

---@type lsp.CompletionList
local EMPTY_RESPONSE = {
  isIncomplete = true,
  items = {},
}

--- Runs a generalized version of the complete (nvim_cmp) or get_completions (blink) methods
---@param callback fun(resp: lsp.CompletionList)
---@param request obsidian.completion.Request
function M.process_completion(callback, request)
  local can_complete, term, in_frontmatter = completion.can_complete(request)

  -- An empty `tags:` item is unambiguous, so list every tag without waiting for input.
  if not (can_complete and term ~= nil and (in_frontmatter or #term >= Obsidian.opts.completion.min_chars)) then
    callback(EMPTY_RESPONSE)
    return
  end

  ---@cast term -nil

  local name = vim.api.nvim_buf_get_name(request.bufnr)
  local own_paths = { [vim.fs.normalize(name)] = true, [tostring(Path.new(name):resolve())] = true }
  local body_start = BufferDocument.get(request.bufnr):body_start_row()

  search.find_tags_async(term, function(tag_locs)
    local tags = {}
    local listed = {} -- Tags already in this note's frontmatter.
    for _, tag_loc in ipairs(tag_locs) do
      local key = tag_module.normalize(tag_loc.tag)
      local range = tag_loc.range
      local own = own_paths[tostring(tag_loc.path)]
      local typing = own
        and range.start_row == request.line
        and range.start_col <= request.character
        and request.character <= range.end_col
      if own and not typing and in_frontmatter and range.start_row < body_start then
        listed[key] = true
      end
      if not typing then
        local item = tags[key] or { name = tag_loc.tag, count = 0 }
        item.count = item.count + 1
        tags[key] = item
      end
    end

    for key in pairs(listed) do
      tags[key] = nil
    end

    local items = {}
    for _, tag_item in pairs(tags) do
      local tag, count = tag_item.name, tag_item.count
      -- Generate context-appropriate text
      local insert_text, label_text
      if in_frontmatter then
        -- Frontmatter: insert tag without # (YAML format)
        insert_text = tag
        label_text = "Tag: " .. tag
      else
        -- Document body: insert tag with # (Obsidian format)
        insert_text = "#" .. tag
        label_text = "Tag: #" .. tag
      end

      -- Calculate the range to replace (the entire #tag pattern)
      local cursor_before = request.cursor_before_line
      local hash_start = string.find(cursor_before, "#[^%s]*$")
      local _, dash_end = string.find(cursor_before, "%-%s")
      local insert_start = hash_start and (hash_start - 1) or dash_end
      local insert_end = #cursor_before
      if not insert_start then
        -- A bare `-` still needs its space.
        insert_start = insert_end
        insert_text = " " .. insert_text
      end

      items[#items + 1] = {
        sortText = tag,
        filterText = hash_start and "#" .. tag or tag,
        label = label_text,
        kind = vim.lsp.protocol.CompletionItemKind.Keyword,
        documentation = {
          kind = "markdown",
          value = string.format("`#%s` — %d occurrence%s", tag, count, count == 1 and "" or "s"),
        },
        textEdit = {
          newText = insert_text,
          range = {
            ["start"] = {
              line = request.line,
              character = insert_start,
            },
            ["end"] = {
              line = request.line,
              character = insert_end,
            },
          },
        },
      }
    end

    callback {
      isIncomplete = true,
      items = items,
    }
  end, { dir = Workspace.dir(name), match = "prefix" })
end

return M
