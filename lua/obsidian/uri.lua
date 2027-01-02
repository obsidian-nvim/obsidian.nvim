local compat = require "obsidian.compat"
local vim_uri = compat.uri

local M = {}

local function char_to_hex(c)
  return string.format("%%%02X", string.byte(c))
end

--- Encode a string for use in a URL.
---@param str string
---@param opts? { keep_path_sep?: boolean }
---@return string
M.encode = function(str, opts)
  opts = opts or {}
  local url = str:gsub("\n", "\r\n")
  url = url:gsub("([%(%)%*%?%[%]%$\"':<>|\\'{}&])", char_to_hex)
  if not opts.keep_path_sep then
    url = url:gsub("/", char_to_hex)
  end
  url = url:gsub(" ", "%%20")
  return url
end

--- Return a URI's normalized scheme. Windows drive paths are not URIs.
---@param value string
---@return string? scheme
M.scheme = function(value)
  local scheme, rest = value:match "^([%a][%w+%-%.]*):(.*)$"
  if not scheme or not rest then
    return nil
  end
  if #scheme == 1 and rest:match "^[\\/]." then
    return nil
  end
  return scheme:lower()
end

---@param value string
---@return boolean is_uri
---@return string? scheme
M.is_uri = function(value)
  local scheme = M.scheme(value)
  return scheme ~= nil, scheme
end

local known_actions = {
  open = true,
  new = true,
  daily = true,
  unique = true,
  search = true,
  ["choose-vault"] = true,
}

--- Whether an action is implemented locally, without loading its handler.
---@param action string
---@return boolean
M.supports = function(action)
  return known_actions[action] == true
end

---@class obsidian.uri.FormatRequest
---@field action string
---@field vault? string
---@field file? string
---@field path? string
---@field name? string
---@field content? string
---@field query? string
---@field heading? string
---@field spacing? string
---@field anchor? string
---@field pane_type? string
---@field clipboard? boolean
---@field silent? boolean
---@field append? boolean
---@field prepend? boolean
---@field overwrite? boolean
---@field filepath? string Advanced URI only.
---@field line? integer Advanced URI only.
---@field params? table Parser metadata, ignored by the formatter.

local string_fields = {
  vault = true,
  file = true,
  path = true,
  name = true,
  content = true,
  query = true,
  heading = true,
  spacing = true,
  anchor = true,
  pane_type = true,
}
local flag_fields = { clipboard = true, silent = true, append = true, prepend = true, overwrite = true }

--- Format decoded fields without executing them. Parsed metadata and wire ordering are not preserved.
--- Formatting does not authorize execution; only call `handle` with trusted input.
--- `local text = assert(require('obsidian.uri').format { action = 'open', file = 'Note' })`
---@param request obsidian.uri.FormatRequest
---@return string? text
---@return string? error
M.format = function(request)
  if type(request) ~= "table" then
    return nil, "Request must be a table"
  end
  local action = request.action
  local advanced = action == "advanced-uri"
  if type(action) ~= "string" or (not M.supports(action) and not advanced) then
    return nil, "Unsupported action"
  end
  ---@type table<string, string|boolean>
  local values = {}
  for key, value in pairs(request) do
    if key == "params" then
      if type(value) ~= "table" then
        return nil, "Invalid params metadata"
      end
    elseif advanced and key == "line" then
      if type(value) ~= "number" or value < 1 or value % 1 ~= 0 or value == math.huge then
        return nil, "Invalid line"
      end
      values.line = tostring(value)
    elseif advanced and (key == "vault" or key == "filepath") then
      if type(value) ~= "string" then
        return nil, "Invalid field: " .. key
      end
      values[key] = value
    elseif not advanced and string_fields[key] then
      if type(value) ~= "string" then
        return nil, "Invalid field: " .. key
      end
      if key ~= "anchor" then
        values[key == "pane_type" and "paneType" or key] = value
      end
    elseif not advanced and flag_fields[key] then
      if type(value) ~= "boolean" then
        return nil, "Invalid field: " .. key
      end
      if value then
        values[key] = true
      end
    elseif key ~= "action" then
      return nil, "Unknown field: " .. tostring(key)
    end
  end

  if request.anchor ~= nil then
    local target = request.path ~= nil and "path" or "file"
    local value = values[target]
    if type(value) ~= "string" or request.anchor:sub(1, 1) ~= "#" then
      return nil, "Anchor requires a target and a leading #"
    end
    if value:find("#", 1, true) then
      return nil, "Conflicting anchors"
    end
    values[target] = value .. request.anchor
  end

  local keys = vim.tbl_keys(values)
  table.sort(keys)
  local parts = {}
  for _, key in ipairs(keys) do
    if values[key] == true then
      parts[#parts + 1] = key
    else
      local value = values[key]
      ---@cast value string
      parts[#parts + 1] = compat.encode_query { [key] = value }
    end
  end
  return "obsidian://" .. action .. (#parts > 0 and "?" .. table.concat(parts, "&") or "")
end

---@class obsidian.uri.Operation
---@field note obsidian.Note|?
---@field interactive boolean|?
---@field data table|?

---@class obsidian.uri.Result: obsidian.uri.Operation
---@field ok boolean
---@field action string
---@field interactive boolean
---@field silent boolean
---@field error string|?

--- Parse query string into decoded key/value pairs.
--- Bare keys are represented as the string "true"; URI flags use presence semantics.
---
---@param qs string|?
---@return table<string, string>
local function parse_query(qs)
  local params = {}
  if not qs or qs == "" then
    return params
  end

  for pair in qs:gmatch "[^&]+" do
    local key, value = pair:match "^([^=]+)=(.*)$"
    if key and value then
      -- '+' means space in form-style query strings.
      params[vim_uri.decode(key)] = vim_uri.decode((value:gsub("+", "%%20")))
    else
      params[vim_uri.decode(pair)] = "true"
    end
  end
  return params
end

---@param value string
---@return string file
---@return string|? anchor
local function split_fragment(value)
  local hash_pos = value:find("#", 1, true)
  if hash_pos then
    return value:sub(1, hash_pos - 1), value:sub(hash_pos)
  end
  return value, nil
end

---@class obsidian.uri.Parsed
---@field action string
---@field params table<string, string>
---@field vault string|?
---@field file string|?
---@field path string|?
---@field name string|?
---@field content string|?
---@field query string|?
---@field heading string|?
---@field spacing string|? Validated during dispatch: auto, newline, or inline.
---@field anchor string|?
---@field clipboard boolean
---@field silent boolean
---@field append boolean
---@field prepend boolean
---@field overwrite boolean
---@field pane_type string|?

--- Parse an `obsidian://` URI.
---
--- Supports standard, vault/file shorthand, and absolute-path shorthand forms.
---
---@param uri string
---@return obsidian.uri.Parsed|? parsed
M.parse = function(uri)
  if type(uri) ~= "string" then
    return nil
  end

  local rest = uri:match "^[Oo][Bb][Ss][Ii][Dd][Ii][Aa][Nn]://(.*)$"
  if not rest then
    return nil
  end

  local action
  ---@type table<string, string>
  local params

  if rest:sub(1, 1) == "/" then
    action = "open"
    params = { path = vim_uri.decode(rest) }
  else
    local before_q, qs = rest:match "^([^?]*)%?(.*)$"
    if before_q then
      -- A query makes the authority unambiguously an action. Unknown actions
      -- remain parseable so dispatch can return a useful unsupported result.
      action = before_q
      params = parse_query(qs)
    elseif known_actions[rest] then
      action = rest
      params = {}
    else
      action = "open"
      local shorthand = rest:gsub("^vault/", "")
      local decoded = vim_uri.decode(shorthand)
      local vault, file = decoded:match "^([^/]+)/(.+)$"
      if vault and file then
        params = { vault = vault, file = file }
      else
        params = { vault = decoded }
      end
    end
  end

  local anchor
  if params.file then
    params.file, anchor = split_fragment(params.file)
  end
  if params.path then
    local path_anchor
    params.path, path_anchor = split_fragment(params.path)
    anchor = path_anchor
  end

  if params.file and params.file:match "%.md$" then
    params.file = params.file:sub(1, -4)
  end

  return {
    action = action,
    params = params,
    vault = params.vault,
    file = params.file,
    path = params.path,
    name = params.name,
    content = params.content,
    query = params.query,
    heading = params.heading,
    spacing = params.spacing,
    anchor = anchor,
    clipboard = params.clipboard ~= nil,
    silent = params.silent ~= nil,
    append = params.append ~= nil,
    prepend = params.prepend ~= nil,
    overwrite = params.overwrite ~= nil,
    pane_type = params.paneType,
  }
end

---@param workspace obsidian.Workspace
local function set_workspace(workspace)
  local Workspace = require "obsidian.workspace"
  if Workspace.current() ~= workspace then
    Workspace.set(workspace)
  end
end

---@param parsed obsidian.uri.Parsed
---@return string|?
local function resolve_workspace(parsed)
  local Path = require "obsidian.path"
  local Workspace = require "obsidian.workspace"
  -- `path` overrides `vault` and `file` in the Obsidian URI contract.
  if parsed.path then
    if not Path.new(parsed.path):is_absolute() then
      return "The path parameter must be absolute"
    end
    local workspace = Workspace.find(parsed.path)
    if not workspace then
      return ("Path is not inside a configured workspace: %s"):format(parsed.path)
    end
    set_workspace(workspace)
    return nil
  end

  if not parsed.vault then
    return nil
  end

  ---@type obsidian.Workspace|?
  local matched
  for _, workspace in ipairs(Workspace.list()) do
    if workspace.name == parsed.vault then
      matched = workspace
      break
    end
  end
  if not matched then
    for _, workspace in ipairs(Workspace.list()) do
      if vim.fs.basename(tostring(workspace.root)) == parsed.vault then
        matched = workspace
        break
      end
    end
  end

  if matched then
    set_workspace(matched)
    return nil
  elseif parsed.vault:match "^%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x$" then
    return ("Vault ID '%s' is not supported; use a configured workspace or vault name"):format(parsed.vault)
  else
    return ("Vault '%s' was not found in configured workspaces"):format(parsed.vault)
  end
end

--- Whether handling a URI can create or modify a file.
---
---@param parsed obsidian.uri.Parsed
---@return boolean
M.is_mutating = function(parsed)
  return parsed.action == "new"
    or parsed.action == "daily"
    or parsed.action == "unique"
    or (parsed.action == "open" and (parsed.append or parsed.prepend or parsed.overwrite))
end

--- Resolve URI target precedence and enforce workspace confinement before creation callbacks.
---@param parsed obsidian.uri.Parsed
---@return obsidian.Path|?
local function resolve_target(parsed)
  local Path = require "obsidian.path"
  local Workspace = require "obsidian.workspace"
  if parsed.action ~= "new" and parsed.action ~= "open" then
    return nil
  end

  local path
  if parsed.path then
    path = Path.new(parsed.path):resolve()
  elseif parsed.file then
    local root = Workspace.current().root
    path = (root / parsed.file):resolve()
    if parsed.action == "open" then
      local markdown = (root / (parsed.file .. ".md")):resolve()
      if require("obsidian._source").exists(markdown) then
        path = markdown
      end
    end
  elseif parsed.action == "new" then
    path = require("obsidian.note").resolve_path {
      id = parsed.name,
      verbatim = parsed.name ~= nil,
      template = Obsidian.opts.note.template,
    }
  else
    return nil
  end

  if parsed.file and parsed.action == "new" then
    path = path:with_suffix(".md", true)
  elseif path.suffix == nil then
    local markdown = path:with_suffix ".md"
    if not require("obsidian._source").exists(path) then
      path = markdown
    end
  end
  path = path:resolve()
  local root = Workspace.current().root:resolve()
  if path ~= root and not root:is_parent_of(path) then
    error(("File escapes the selected workspace: %s"):format(path), 0)
  end
  return path
end

--- Dispatch a parsed URI. Handlers resolve operations; this boundary owns URI
--- content/opening policy and results. External callbacks are not executed.
---@param parsed obsidian.uri.Parsed
---@return obsidian.uri.Result
M.dispatch = function(parsed)
  local Workspace = require "obsidian.workspace"
  local log = require "obsidian.log"
  local ok, operation = pcall(function()
    if not known_actions[parsed.action] then
      error(("Unsupported action '%s'"):format(parsed.action), 0)
    end
    if Obsidian == nil or not Workspace.current(true) then
      error("obsidian.nvim is not set up", 0)
    end

    -- Do not mutate the caller's parsed request when applying protocol defaults.
    parsed = vim.deepcopy(parsed)
    if parsed.heading and (parsed.action == "new" or parsed.action == "daily") and not parsed.prepend then
      parsed.append = true
    end
    if parsed.heading ~= nil or parsed.spacing ~= nil then
      if not parsed.append and not parsed.prepend then
        error("The heading and spacing URI parameters require append or prepend", 0)
      end
      if parsed.spacing and not vim.list_contains({ "auto", "newline", "inline" }, parsed.spacing) then
        error(("Unsupported spacing '%s'"):format(parsed.spacing), 0)
      end
    end

    local workspace_error = resolve_workspace(parsed)
    if workspace_error then
      error(workspace_error, 0)
    end
    if parsed.clipboard then
      local clipboard = vim.fn.getreg "+"
      if type(clipboard) == "string" and clipboard ~= "" then
        parsed.content = clipboard
      end
    end
    ---@type fun(parsed: obsidian.uri.Parsed, path: obsidian.Path|?): obsidian.uri.Operation
    local handler = require("obsidian.uri.handlers." .. parsed.action)
    local resolved = handler(parsed, resolve_target(parsed))
    local note = resolved.note
    if note then
      local existed = note.bufnr ~= nil or (note.path ~= nil and require("obsidian._source").exists(note.path))
      local content = parsed.content
      if not existed then
        if parsed.action == "new" and content ~= nil and not parsed.heading then
          note:save { content = content, insert_frontmatter = false }
          content = nil
        else
          note = note:write()
          resolved.note = note
        end
      end

      if content ~= nil then
        if parsed.append or parsed.prepend or parsed.action == "unique" or (not existed and not parsed.overwrite) then
          local spacing = parsed.spacing or "auto"
          ---@cast spacing "auto"|"newline"|"inline"
          note:insert_text(content, {
            target = parsed.heading and "section" or "body",
            section = parsed.heading and (vim.trim(parsed.heading):gsub("^#+%s*", "")) or nil,
            ignore_case = true,
            include_children = true,
            placement = parsed.prepend and not parsed.append and "top" or "bot",
            spacing = spacing,
            on_section_missing = "error",
            insert_frontmatter = false,
          })
        elseif parsed.overwrite then
          note:save { content = content, insert_frontmatter = false }
        end
      end
      if not parsed.silent or parsed.action == "open" or parsed.action == "unique" then
        note:open {
          sync = true,
          anchor = parsed.anchor and not vim.startswith(parsed.anchor, "#^") and parsed.anchor or nil,
          block = parsed.anchor and vim.startswith(parsed.anchor, "#^") and parsed.anchor:sub(3) or nil,
          open_strategy = ({ tab = "tab", split = "hsplit" })[parsed.pane_type],
        }
        if parsed.pane_type and parsed.pane_type ~= "tab" and parsed.pane_type ~= "split" then
          log.warn("Unsupported paneType '%s', using configured open strategy", parsed.pane_type)
        end
      end
    end
    return resolved
  end)

  ---@type obsidian.uri.Result
  local result = {
    ok = ok,
    action = parsed.action,
    interactive = ok and operation.interactive == true,
    silent = parsed.silent and (not ok or parsed.action == "new" or parsed.action == "daily"),
    note = ok and operation.note or nil,
    data = ok and operation.data or nil,
    error = not ok and tostring(operation) or nil,
  }
  if not ok then
    log.err("Obsidian URI '%s' failed: %s", parsed.action, result.error)
  end

  return result
end

--- Execute a trusted obsidian:// URI. Parsing or formatting does not grant authorization.
---@param uri string
---@return obsidian.uri.Result
M.handle = function(uri)
  local parsed = M.parse(uri)
  if not parsed then
    return {
      ok = false,
      action = "invalid",
      interactive = false,
      silent = false,
      error = "Not an obsidian:// URI",
    }
  end
  return M.dispatch(parsed)
end

return M
