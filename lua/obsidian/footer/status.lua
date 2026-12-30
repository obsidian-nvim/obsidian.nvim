local Workspace = require "obsidian.workspace"
local search = require "obsidian.search"

---@class obsidian.footer.Status
---@field words integer
---@field chars integer
---@field properties integer
---@field backlinks integer?

---@param note obsidian.Note
---@param update_backlinks? boolean
---@param callback? fun(status: obsidian.footer.Status)
---@return obsidian.footer.Status?
return function(note, update_backlinks, callback)
  local wc = vim.api.nvim_buf_call(note.bufnr or 0, vim.fn.wordcount)
  local info = {
    words = wc.visual_words or wc.words,
    chars = wc.visual_chars or wc.chars,
    properties = vim.tbl_count(note:frontmatter()),
  }

  local function finish(backlinks)
    info.backlinks = backlinks
    if callback then
      callback(info)
    else
      return info
    end
  end

  if update_backlinks == false then
    return finish(nil)
  end

  local cache = require "obsidian.cache"
  if cache.is_enabled(note.path) then
    local function cached_status()
      local rows = require("obsidian._source").rows(Workspace.dir(note.path))
      return finish(cache.notes.backlink_count(note, rows))
    end
    if cache.is_ready() then
      return cached_status()
    elseif callback then
      return cache.when_ready(cached_status)
    end
  end

  if not callback then
    return finish(#search.find_backlinks(note))
  end
  search.find_backlinks_async(note, function(matches)
    finish(#matches)
  end)
end
