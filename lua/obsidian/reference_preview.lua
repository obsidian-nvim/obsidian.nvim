---Render unresolved references for both picker previews and completion docs.
---@param vault string
---@param references obsidian.api.NoteCreationReference[]
---@return string[]
return function(vault, references)
  -- Don't reorder the index's references or change the source chosen for creation.
  local sorted = vim.list_extend({}, references)
  table.sort(sorted, function(a, b)
    if a.filename ~= b.filename then
      return a.filename < b.filename
    elseif a.lnum ~= b.lnum then
      return a.lnum < b.lnum
    else
      return a.col < b.col
    end
  end)
  local lines = {}
  for i, ref in ipairs(sorted) do
    if i > 1 then
      lines[#lines + 1] = ""
    end
    lines[#lines + 1] = ("%s:%d:%d"):format(vim.fs.relpath(vault, ref.filename), ref.lnum, ref.col)
    lines[#lines + 1] = ""
    lines[#lines + 1] = "```markdown"
    lines[#lines + 1] = ref.raw
    lines[#lines + 1] = "```"
  end
  return lines
end
