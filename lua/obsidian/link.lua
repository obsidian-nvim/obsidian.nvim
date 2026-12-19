local vim_uri = require("obsidian.compat").uri
local Path = require "obsidian.path"
local filetypes = require "obsidian.filetypes"
local search = require "obsidian.search"
local attachment = require "obsidian.attachment"
local api = require "obsidian.api"
local Workspace = require "obsidian.workspace"
local parser = require "obsidian.link.parser"
local uri = require "obsidian.uri"
local fs_util = require "obsidian.util.fs"

local operations = require "obsidian.link.operations"

local M = {
  parse = parser.parse,
  format = parser.format,
  _prepare_text = operations._prepare_text,
}

-- Keep the public table-based calls while internal edits use positional arguments.
---@param opts { bufnr: integer, range: obsidian.Range, text: string }
function M.replace(opts)
  operations.replace(opts.bufnr, opts.range, opts.text)
end

---@param opts { bufnr: integer, pos: obsidian.Pos, text: string }
function M.insert(opts)
  operations.insert(opts.bufnr, opts.pos, opts.text)
end

---@param opts { bufnr: integer, ref: obsidian.parse.Ref }
---@return string?
function M.unlink(opts)
  return operations.unlink(opts.bufnr, opts.ref)
end

---@param path string|obsidian.Path
---@return obsidian.Path
local function normalize_path(path)
  return Path.new(path):resolve()
end

---@param target string
---@return string
local function decode_link_target(target)
  return (vim_uri.decode(target):gsub("\\", "/"))
end

---@param target string
---@return string
local function normalize_link_target(target)
  while vim.startswith(target, "./") do
    target = target:sub(3)
  end
  return (target:gsub("^/+", ""))
end

---@param target string
---@param source_file string|?
---@return string|?
local function missing_attachment_path(target, source_file)
  if target == "" then
    return nil
  end

  local source_dir = source_file and source_file ~= "" and Path.new(vim.fs.dirname(source_file)) or nil
  local root = Workspace.dir(source_file)
  local candidates = {}
  if vim.startswith(target, "/") then
    candidates[1] = Path.new(vim.fs.joinpath(root, target:sub(2)))
  elseif target:find("/", 1, true) then
    if source_dir then
      candidates[#candidates + 1] = source_dir / target
    end
    candidates[#candidates + 1] = Path.new(vim.fs.joinpath(root, target))
  else
    return vim.fs.normalize(attachment.resolve_attachment_path(target, source_file))
  end

  for _, candidate in ipairs(candidates) do
    local abs = vim.fs.normalize(tostring(candidate:resolve()))
    if fs_util.is_subpath(abs, root) then
      return abs
    end
  end
end

---@param target string
---@param source_file string|?
---@param predictions? table
---@return string|?
local function missing_note_path(target, source_file, predictions)
  if target == "" or vim.endswith(target, "/") then
    return nil
  end

  local opts = { check_invalid_filename = false, source_path = source_file }
  if vim.startswith(target, "/") then
    opts.id = target
  elseif source_file and (vim.startswith(target, "./") or vim.startswith(target, "../")) then
    opts.id = vim.fs.basename(target)
    opts.dir = tostring((Path.new(vim.fs.dirname(source_file)) / vim.fs.dirname(target)):resolve())
  else
    opts.id = normalize_link_target(target)
  end

  local Note = require "obsidian.note"
  local _, path = Note._resolve_id_path(opts, nil, predictions)
  return vim.fs.normalize(tostring(path))
end

--- Expected absolute path for a decoded destination with its fragment removed.
---@param target string
---@param source_file string|? Absolute path to the note containing the link.
---@param predictions? table
---@return string|?
function M.missing_destination_path(target, source_file, predictions)
  if target == "" or uri.is_uri(target) then
    return nil
  end

  if attachment.is_attachment_path(target) then
    return missing_attachment_path(target, source_file)
  end

  return missing_note_path(target, source_file, predictions)
end

--- Expected absolute path for a link target that does not exist yet.
---@param location string
---@param source_file string|? Absolute path to the note containing the link.
---@return string|?
function M.missing_link_path(location, source_file)
  local target = parser.parse(decode_link_target(location))
  return M.missing_destination_path(target, source_file)
end

--- TODO: use in definition handler later,

---@param location string
---@param source_path string|? path of the note containing the link, used to resolve relative paths.
---@return string|?
M.resolve_link_path = function(location, source_path)
  if uri.is_uri(location) then
    return nil
  end

  location = parser.parse(location)

  if location == "" then
    return
  end

  if attachment.is_attachment_path(location) then
    local path = attachment._resolve(location, { filename = source_path })
    if path then
      return tostring(normalize_path(path))
    end
    return nil
  end

  local current_path = source_path or vim.api.nvim_buf_get_name(0)
  local current_dir = current_path ~= "" and vim.fs.dirname(current_path) or nil
  local workspace_dir = Workspace.dir(current_path ~= "" and current_path or nil)

  -- Prefer an exact note next to the source over a same-named note elsewhere.
  if current_dir and not Path.new(location):is_absolute() then
    local source_location = location
    if filetypes.kind(source_location) ~= "note" then
      source_location = source_location .. ".md"
    end
    local source_candidate = Path.new(current_dir) / source_location
    if source_candidate:is_file() then
      return tostring(normalize_path(source_candidate))
    end
  end

  local notes = search.resolve_note(location, {
    dir = workspace_dir,
    buf_dir = current_dir,
  })

  if not vim.tbl_isempty(notes) and notes[1] ~= nil then
    return tostring(notes[1].path)
  end
end

--- For gf and other goto file operations to work.
---@param fname string|?
---@return string|?
M.includeexpr = function(fname)
  local link = api.cursor_link()
  local location = fname

  if link then
    local ref = require("obsidian.parse.refs").parse(link)
    location = ref and ref.target or location
  end

  if not location then
    return
  end

  local decoded = vim_uri.decode(location)
  if decoded then
    ---@cast decoded string
    location = decoded
  end
  return M.resolve_link_path(location)
end

return M
