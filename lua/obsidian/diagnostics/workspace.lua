--- Workspace pull MVP: a path we can check without guessing an Obsidian alias,
--- running a search for every link, or assuming the active cache is complete.
local api = require "obsidian.api"
local fs = require "obsidian.fs"
local Document = require "obsidian.parse.document"
local Range = require "obsidian.range"
local is_subpath = require("obsidian.util.fs").is_subpath
local M = {}

---@param root string?
---@return obsidian.Workspace?
function M.enabled(root)
  local ws = root and api.find_workspace(root)
  if ws and vim.fs.normalize(tostring(ws.root)) == root then
    local opts = api._workspace_opts(ws).diagnostics
    if opts.enabled and opts.workspace then
      return ws
    end
  end
end

---@param doc obsidian.parse.Document
---@param source string
---@param root string
---@return lsp.Diagnostic[]
function M.broken_links(doc, source, root)
  local items, missing = {}, {}
  require("obsidian.diagnostics.references").each_ref(doc, function(ref)
    local raw = ref.target
    if ref.kind ~= "markdown" or not raw:match "^%.%./" and not raw:match "^%./" then
      return
    end
    local target = vim.uri_decode(raw)
    if not target:match "%.md$" or target:find "[%z\r\n?\\]" then
      return
    end
    local path = vim.fs.normalize(vim.fs.joinpath(vim.fs.dirname(source), target), { expand_env = false })
    if not is_subpath(path, root) then
      return
    end
    if missing[path] == nil then
      local stat, _, code = vim.uv.fs_stat(path)
      missing[path] = (stat ~= nil and stat.type == "directory") or code == "ENOENT" or code == "ENOTDIR"
    end
    if missing[path] then
      local paren = assert(ref.raw:find("](", 1, true), "missing Markdown destination")
      local row, col = ref.range.start_row, ref.range.start_col + paren + 1
      items[#items + 1] = {
        code = "broken_relative_link",
        source = "obsidian-ls",
        severity = vim.lsp.protocol.DiagnosticSeverity.Warning,
        range = Range.to_lsp(Range.new(row, col, row, col + #raw), "utf-8"),
        message = ("No Markdown file at '%s' relative to this note. Update the path or create the file."):format(
          target
        ),
      }
    end
  end)
  return items
end

---@param path string
---@param root string
---@return lsp.Diagnostic[]
---@return integer|vim.NIL
local function inspect(path, root)
  -- bufnr() does not load/create the buffer, unlike uri_to_bufnr().
  local buf = vim.fn.bufnr(path)
  if buf >= 0 and vim.api.nvim_buf_get_name(buf) == path and vim.api.nvim_buf_is_loaded(buf) then
    return M.broken_links(require("obsidian.document").get(buf), path, root), vim.lsp.util.buf_versions[buf] or vim.NIL
  end
  local lines = fs.read_lines(path)
  return lines and M.broken_links(Document.parse(lines), path, root) or {}, vim.NIL
end

--- Identify diagnostic *contents*, not the source mtime: creating a target can
--- fix a link without changing the source. Hash ordered arrays, not Lua maps.
local function result_id(items)
  local key = {}
  for _, item in ipairs(items) do
    key[#key + 1] = { item.range.start.line, item.range.start.character, item.range["end"].character, item.message }
  end
  return vim.fn.sha256(vim.json.encode(key))
end

local function file_report(path, uri, root, previous_id)
  local items, version = inspect(path, root)
  if #items == 0 then
    if previous_id then
      return { uri = uri, version = version, kind = "full", items = {} }
    end
    return nil
  end
  local id = result_id(items)
  if id == previous_id then
    return { uri = uri, version = version, kind = "unchanged", resultId = id }
  end
  return { uri = uri, version = version, kind = "full", resultId = id, items = items }
end

---@param params lsp.WorkspaceDiagnosticParams
---@param reply function
---@param root string?
---@return function? cancel
function M.pull(params, reply, _, root)
  local previous, reports = {}, {}
  for _, id in ipairs(params.previousResultIds or {}) do
    if root and vim.startswith(id.uri, "file:") and is_subpath(vim.uri_to_fname(id.uri), root) then
      previous[id.uri] = id.value
    end
  end
  local function finish()
    -- Don't allocate editor buffers for thousands of clean notes. Retract
    -- previously reported URIs, including deleted, ignored or disabled ones.
    for uri in pairs(previous) do
      reports[#reports + 1] = { uri = uri, version = vim.NIL, kind = "full", items = {} }
    end
    reply(nil, { items = reports })
  end
  local ws = M.enabled(root)
  if not ws or not root then
    finish()
    return
  end
  local opts = api._workspace_opts(ws)
  local templates = api.templates_dir(ws)
  local ignored = require("obsidian.ignore")._build_ignore_checker(opts.file.ignore_filters or {})
  local function exclude(path)
    return templates and is_subpath(path, tostring(templates))
      or ignored and ignored:check(vim.fs.relpath(root, path) or path)
      or false
  end

  local cancelled = false
  local stop_walk = fs.find_files_async(root, {
    -- Own workspace options, never those of the active editor window.
    ignore = false,
    prune = function(path)
      return exclude(path) or api.find_workspace(path) ~= ws
    end,
    predicate = function(path)
      return vim.endswith(path, ".md") and not exclude(path)
    end,
  }, function(paths)
    local i = 1
    local function batch()
      if cancelled then
        return
      end
      local last = math.min(i + 7, #paths)
      for n = i, last do
        local path = assert(paths[n], "missing scan path")
        local uri = vim.uri_from_fname(path)
        local ok, report = pcall(file_report, path, uri, root, previous[uri])
        if not ok then
          return reply({ code = -32603, message = tostring(report) }, nil)
        end
        if report then
          reports[#reports + 1] = report
        end
        previous[uri] = nil
      end
      i = last + 1
      if i <= #paths then
        vim.schedule(batch)
      else
        finish()
      end
    end
    batch()
  end)
  return function()
    cancelled = true
    stop_walk()
    reply({ code = -32800, message = "Workspace diagnostics cancelled" }, nil)
  end
end

return M
