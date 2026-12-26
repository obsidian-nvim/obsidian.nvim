local vim_uri = require("obsidian.compat").uri
local BufferDocument = require "obsidian.document"
local Path = require "obsidian.path"
local api = require "obsidian.api"
local log = require "obsidian.log"
local refs = require "obsidian.parse.refs"
local search = require "obsidian.search"

---@alias obsidian.rename.FileEdits table<string, lsp.TextEdit[]>

---@class obsidian.rename.CollectedRef
---@field path string
---@field row integer
---@field ref obsidian.parse.Ref

---@class (exact) obsidian.rename.Opts
---@field apply? boolean Apply the workspace edit. Defaults to true.
---@field dir? string|obsidian.Path Directory searched for tags. Defaults to the current workspace.

---@alias obsidian.rename.Callback fun(err: string|?, edit: lsp.WorkspaceEdit|?)

--- Helpers shared by the rename of every element (tag, heading, block id, footnote).
local M = {}

---@param row integer
---@param start_col integer
---@param end_col integer
---@return lsp.Range
M.range = function(row, start_col, end_col)
  return {
    start = { line = row, character = start_col },
    ["end"] = { line = row, character = end_col },
  }
end

--- The `#`-separated fragment components of a wiki/markdown ref, with absolute
--- 0-indexed byte columns. A block component is the one starting with `^`.
---@param ref obsidian.parse.Ref
---@return { text: string, col: integer }[]
M.fragment_components = function(ref)
  local raw = ref.raw
  local from, to
  if ref.kind == "wiki" then
    from = raw:find("#", ref.embed and 4 or 3, true)
    local pipe = from and raw:find("|", from, true)
    to = (pipe or #raw - 1) - 1
  else
    -- The markdown label may contain `#`, so start after `](`.
    local paren = raw:find("](", 1, true)
    from = paren and raw:find("#", paren + 2, true)
    to = #raw - 1
  end

  local out = {}
  if not from then
    return out
  end
  local pos = from + 1
  while pos <= to + 1 do
    local nxt = raw:find("#", pos, true)
    if not nxt or nxt > to then
      nxt = to + 1
    end
    if nxt > pos then
      out[#out + 1] = { text = raw:sub(pos, nxt - 1), col = ref.range.start_col + pos - 1 }
    end
    pos = nxt + 1
  end
  return out
end

---@param path string|obsidian.Path
---@return string
M.path_key = function(path)
  return vim.fs.normalize(tostring(Path.new(path):resolve()))
end

---@param file_edits obsidian.rename.FileEdits
---@param path string
---@param range lsp.Range
---@param text string
M.add_edit = function(file_edits, path, range, text)
  file_edits[path] = file_edits[path] or {}
  table.insert(file_edits[path], { range = range, newText = text })
end

---File renames persist their reference fixes, but must not save unrelated
---buffers or commit a user's pending edits to a referencing note. Capture
---which paths were clean *before* applying the workspace edit.
---@param paths table<string, boolean>
---@param opts? { noautocmd?: boolean }
---@return fun()
function M.save_clean_references(paths, opts)
  local noautocmd = opts and opts.noautocmd or false
  local source = require "obsidian._source"
  local clean = {}
  for path in pairs(paths) do
    local buf = source.buffer(path)
    if not buf or not vim.bo[buf].modified then
      clean[#clean + 1] = path
    end
  end
  return function()
    for _, path in ipairs(clean) do
      local buf = source.buffer(path)
      if buf and vim.bo[buf].modified then
        vim.api.nvim_buf_call(buf, function()
          vim.cmd.update { mods = { silent = true, noautocmd = noautocmd } }
        end)
        -- Writes without hooks or an attached client won't produce didSave.
        if noautocmd or not vim.lsp.get_clients({ name = "obsidian-ls", bufnr = buf })[1] then
          require("obsidian.lsp.watchfiles").saved(path)
        end
      end
    end
  end
end

--- One `WorkspaceEdit`: identical ranges deduplicated, edits sorted last to first.
---@param file_edits obsidian.rename.FileEdits
---@return lsp.WorkspaceEdit|?
M.to_workspace_edit = function(file_edits)
  local changes = {}
  for path, edits in pairs(file_edits) do
    local seen, unique = {}, {}
    for _, edit in ipairs(edits) do
      local r = edit.range
      local key = ("%d:%d:%d:%d"):format(r.start.line, r.start.character, r["end"].line, r["end"].character)
      if not seen[key] then
        seen[key] = true
        unique[#unique + 1] = edit
      end
    end
    changes[#changes + 1] = {
      textDocument = { uri = vim_uri.from_fname(path), version = vim.NIL },
      edits = unique,
    }
  end
  table.sort(changes, function(a, b)
    return a.textDocument.uri < b.textDocument.uri
  end)
  return #changes > 0 and { documentChanges = changes } or nil
end

--- Every ref pointing at the note of `bufnr`: `[[#...]]` refs of the buffer itself
--- plus every link to the note found in the vault. The vault search already drops
--- code and comments.
---@param bufnr integer
---@param callback fun(collected: obsidian.rename.CollectedRef[])
M.collect_refs = function(bufnr, callback)
  local note = api.current_note(bufnr)
  if not note then
    log.err "Current buffer is not a note inside the vault"
    return callback {}
  end

  ---@type obsidian.rename.CollectedRef[]
  local out = {}
  local own = M.path_key(vim.api.nvim_buf_get_name(bufnr))
  local document = BufferDocument.get(bufnr)
  for row = 0, #document.lines - 1 do
    for _, ref in ipairs(refs.on_row(document, row)) do
      if ref.target == "" then
        out[#out + 1] = { path = own, row = row, ref = ref }
      end
    end
  end

  search.find_backlinks_async(note, function(matches)
    for _, match in ipairs(matches) do
      for _, ref in ipairs(refs.extract(match.text, { row = match.line - 1, lexical = true })) do
        if ref.range.start_col + (ref.embed and 1 or 0) == match.start then
          out[#out + 1] = { path = M.path_key(match.path), row = match.line - 1, ref = ref }
        end
      end
    end
    callback(out)
  end)
end

--- `(opts, callback)` of a rename: `opts` may be the callback itself. Returns nil when
--- `apply = false` comes without a callback, since the edit would be lost.
---@param opts? obsidian.rename.Opts|obsidian.rename.Callback
---@param callback? obsidian.rename.Callback
---@return obsidian.rename.Opts? opts
---@return obsidian.rename.Callback? callback
M.args = function(opts, callback)
  if type(opts) == "function" then
    return {}, opts
  end
  opts = opts or {}
  if opts.apply == false and not callback then
    log.err "callback is required when rename opts.apply is false"
    return nil, nil
  end
  return opts, callback
end

---@param err string
---@param callback obsidian.rename.Callback|?
M.fail = function(err, callback)
  log.err(err)
  if callback then
    callback(err, nil)
  end
end

--- Apply `edit` unless `opts.apply == false`, then hand it to `callback`.
---@param opts obsidian.rename.Opts
---@param callback obsidian.rename.Callback|?
---@param edit lsp.WorkspaceEdit|?
M.finish = function(opts, callback, edit)
  if opts.apply ~= false and edit then
    vim.lsp.util.apply_workspace_edit(edit, "utf-8")
  end
  if callback then
    callback(nil, edit)
  end
end

return M
