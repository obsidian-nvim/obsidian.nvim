local refs = require "obsidian.parse.refs"
local api = require "obsidian.api"
local attachment = require "obsidian.attachment"
local Path = require "obsidian.path"

local M = {}

---@param path string
---@return boolean
local function rm(path)
  if not vim.uv.fs_lstat(path) then
    return false
  end

  local ok = pcall(vim.fs.rm, path, { recursive = true })
  if ok then
    require("obsidian.lsp.watchfiles").handle { { type = "deleted", path = path } }
  end
  return ok
end

--- Delete this note.
---
---@param opts obsidian.note.DeleteOpts|?
---@return obsidian.note.DeleteResult
M.delete = function(self, opts)
  opts = opts or {}

  local path = assert(self.path, "note has no path")
  local abs_path = tostring(Path.new(path):resolve())

  local result = {
    deleted = false,
    cancelled = false,
    attachments = {},
  }

  if opts.confirm_backlinks ~= false then
    local matches = self:backlinks()
    if matches and #matches > 0 then
      local prompt = ("'%s' is referenced in %d place(s). Delete anyway?"):format(self:display_name(), #matches)
      if api.confirm(prompt) ~= "Yes" then
        result.cancelled = true
        return result
      end
    end
  end

  if opts.confirm_attachments ~= false then
    for _, link in ipairs(self:links()) do
      local ref = refs.parse(link.link)
      local loc = ref and ref.target or nil
      if loc and attachment.is_attachment_path(loc) then
        local resolved = attachment.resolve_attachment_path(loc, abs_path)
        if resolved and vim.uv.fs_stat(resolved) then
          local prompt = ("Note contains attachment '%s'. Delete it too?"):format(vim.fs.basename(resolved))
          if api.confirm(prompt) == "Yes" then
            local attachment_result = {
              path = resolved,
              deleted = rm(resolved),
            }
            result.attachments[#result.attachments + 1] = attachment_result
          end
        end
      end
    end
  end

  result.deleted = rm(abs_path)

  return result
end

return M
