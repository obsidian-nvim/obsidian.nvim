local Path = require "obsidian.path"
local attachment = require "obsidian.attachment"
local api = require "obsidian.api"
local parser = require "obsidian.link.parser"
local resolver = require "obsidian.link._resolver"
local uri = require "obsidian.uri"
local fs_util = require "obsidian.util.fs"

local operations = require "obsidian.link.operations"

local M = {
  parse = parser.parse,
  format = parser.format,
  replace = operations.replace,
  insert = operations.insert,
  unlink = operations.unlink,
  _prepare_text = operations._prepare_text,
}

---@param target string
---@return string
local function decode_link_target(target)
  return (vim.uri_decode(target):gsub("\\", "/"))
end

---@param target string
---@return string
local function normalize_link_target(target)
  target = decode_link_target(target)
  while vim.startswith(target, "./") do
    target = target:sub(3)
  end
  return (target:gsub("^/+", ""))
end

---@param location string
---@param source_file string|?
---@return string|?
local function missing_attachment_path(location, source_file)
  local target = decode_link_target(location)
  if target == "" then
    return nil
  end

  local source_dir = source_file and source_file ~= "" and Path.new(vim.fs.dirname(source_file)) or nil
  local candidates = {}
  if vim.startswith(target, "/") then
    candidates[1] = Obsidian.dir / target:sub(2)
  elseif target:find("/", 1, true) then
    if source_dir then
      candidates[#candidates + 1] = source_dir / target
    end
    candidates[#candidates + 1] = Obsidian.dir / target
  else
    return vim.fs.normalize(attachment.resolve_attachment_path(target, source_file))
  end

  for _, candidate in ipairs(candidates) do
    local abs = vim.fs.normalize(tostring(candidate:resolve()))
    if fs_util.is_subpath(abs, tostring(Obsidian.dir)) then
      return abs
    end
  end
end

---@param location string
---@param source_file string|?
---@return string|?
local function missing_note_path(location, source_file)
  local target = decode_link_target(location)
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
  local _, path = Note._resolve_id_path(opts)
  return vim.fs.normalize(tostring(path))
end

--- Expected absolute path for a link target that does not exist yet.
---
---@param location string
---@param source_file string|? Absolute path to the note containing the link.
---@return string|?
M.missing_link_path = function(location, source_file)
  if uri.is_uri(location) then
    return nil
  end

  location = parser.parse(location)

  if location == "" then
    return
  end

  if attachment.is_attachment_path(location) then
    return missing_attachment_path(location, source_file)
  end

  return missing_note_path(location, source_file)
end

---@param location string
---@param source_path string? Path of the note containing the link.
---@return string?
M.resolve_link_path = function(location, source_path)
  return resolver.resolve_path(location, source_path)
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

  local decoded = vim.uri_decode(location)
  if decoded then
    ---@cast decoded string
    location = decoded
  end
  return M.resolve_link_path(location)
end

return M
