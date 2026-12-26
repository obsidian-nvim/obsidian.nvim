local api = require "obsidian.api"
local filetypes = require "obsidian.filetypes"
local rename = require "obsidian.note.rename"
local Workspace = require "obsidian.workspace"

-- A completed move needs text edits only. Explicit note and attachment renames
-- already included those edits, so they publish without update_references.
require("obsidian.lsp.watchfiles").register_handler(function(events, _, opts)
  if not opts or not opts.update_references then
    return
  end

  local paths = {}
  for _, event in ipairs(events) do
    if event.type == "renamed" and filetypes.kind(event.new_path) == "note" then
      paths[#paths + 1] = event
    end
  end
  if #paths == 0 then
    return
  end

  local destination = opts.folder or paths[1].new_path
  local workspace = Workspace.find(destination)
  if not workspace then
    return
  end
  local auto_update = Workspace.options(workspace).link.auto_update
  rename.build_edit_for_paths(paths, {
    include_file_rename = false,
    include_stem_refs = not opts.folder,
    dir = tostring(workspace.root),
  }, function(edit, meta)
    if not edit then
      return
    end
    if not auto_update then
      local name = vim.fs.basename(destination)
      local prompt = ("Update %d reference(s) across %d file(s) for renamed %s '%s'?"):format(
        meta.count,
        vim.tbl_count(meta.path_lookup),
        opts.folder and "folder" or "note",
        opts.folder and name or name:gsub("%.md$", "")
      )
      if api.confirm(prompt) ~= "Yes" then
        return
      end
    end

    if opts.apply_edit then
      opts.apply_edit(edit)
    else
      -- Moving a note should not generate frontmatter in the referring notes.
      local save = require("obsidian.util.rename").save_clean_references(meta.path_lookup, { noautocmd = true })
      vim.lsp.util.apply_workspace_edit(edit, "utf-8")
      save()
    end
  end)
end)
