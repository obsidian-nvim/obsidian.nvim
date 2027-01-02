local api = require "obsidian.api"
local uri = require "obsidian.uri"
local Workspace = require "obsidian.workspace"
local runtime = require "obsidian.runtime"
local Path = require "obsidian.path"
local search = require "obsidian.search"
local refs = require "obsidian.parse.refs"
local log = require "obsidian.log"

---@param path? string|obsidian.Path
---@param workspace_dir string
local function open_in_app(path, workspace_dir)
  local vault_name = vim.fs.basename(workspace_dir)
  local open_func = Obsidian.opts.open.func
  ---@cast open_func -nil
  if path then
    path = tostring(path)
    if runtime.get_os() == runtime.OSType.Windows then
      path = path:gsub("/", "\\")
    end
  end

  local request
  if path and Obsidian.opts.open.use_advanced_uri then
    request = { action = "advanced-uri", vault = vault_name, filepath = path, line = vim.api.nvim_win_get_cursor(0)[1] }
  else
    request = { action = "open", vault = vault_name, file = path }
  end
  local text, err = uri.format(request)
  if not text then
    return log.err("Could not format Obsidian URI: %s", err)
  end
  open_func(text)
end

---@param data obsidian.commands.Args
return function(data)
  ---@type string|?
  local search_term, path

  if data.args and data.args:len() > 0 then
    search_term = data.args
  else
    local link_string, _ = api.cursor_link()
    if link_string then
      local ref = refs.parse(link_string) -- TODO: jump to exact anchor/block
      search_term = ref and ref.target or nil
    end
  end

  local source_path = vim.api.nvim_buf_get_name(0)
  local workspace_dir = Workspace.dir(source_path ~= "" and source_path or nil)

  if search_term and vim.trim(search_term) ~= "" then
    search.resolve_note_async(search_term, function(notes)
      if vim.tbl_isempty(notes) then
        return log.err "Note under cursor is not resolved"
      end
      local note = notes[1]
      ---@cast note -nil
      local note_path = note.path
      ---@cast note_path -nil
      open_in_app(note_path:vault_relative_path(), workspace_dir)
    end, { dir = workspace_dir, buf_dir = source_path ~= "" and vim.fs.dirname(source_path) or nil })
  else
    -- Otherwise use the path of the current buffer.
    path = Path.new(source_path):vault_relative_path()
    open_in_app(path, workspace_dir)
  end
end
