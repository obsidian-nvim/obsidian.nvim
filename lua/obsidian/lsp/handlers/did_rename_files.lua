local vim_uri = require("obsidian.compat").uri
local filetypes = require "obsidian.filetypes"
local fs = require "obsidian.fs"
local watchfiles = require "obsidian.lsp.watchfiles"

---@param params lsp.RenameFilesParams
---@param dispatchers table
return function(params, dispatchers)
  if not params or not params.files then
    return
  end

  local function apply_edit(edit)
    dispatchers.server_request("workspace/applyEdit", {
      label = "Update renamed note references",
      edit = edit,
    })
  end

  for _, file in ipairs(params.files) do
    local old_path = vim_uri.to_fname(file.oldUri)
    local new_path = vim_uri.to_fname(file.newUri)
    if vim.fn.isdirectory(new_path) == 1 then
      -- Index every moved file, but search for references just once per folder.
      ---@type obsidian.FileEvent[]
      local events = {}
      for path in fs.walk(new_path, { sort_by = false }) do
        if filetypes.kind(path) then
          local relative = assert(vim.fs.relpath(new_path, path))
          events[#events + 1] = { type = "renamed", old_path = vim.fs.joinpath(old_path, relative), new_path = path }
        end
      end
      watchfiles.handle(events, { update_references = true, folder = new_path, apply_edit = apply_edit })
    else
      watchfiles.handle({ { type = "renamed", old_path = old_path, new_path = new_path } }, {
        update_references = true,
        apply_edit = apply_edit,
      })
    end
  end
end
