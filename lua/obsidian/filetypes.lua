local Path = require "obsidian.path"
local fs_util = require "obsidian.util.fs"

local M = {}

M.note_extensions = {
  "md",
  "markdown",
  "qmd",
  "base",
}

M.attachment_extensions = {
  "canvas",
  "avif",
  "bmp",
  "gif",
  "jpg",
  "jpeg",
  "jxl",
  "png",
  "svg",
  "webp",
  "flac",
  "m4a",
  "mp3",
  "ogg",
  "wav",
  "3gp",
  "mkv",
  "mov",
  "mp4",
  "ogv",
  "webm",
  "pdf",
}

---@param extensions string[]
---@return table<string, boolean>
local function extension_set(extensions)
  local set = {}
  for _, ext in ipairs(extensions) do
    set[ext] = true
  end
  return set
end

local note_extensions = extension_set(M.note_extensions)
local attachment_extensions = extension_set(M.attachment_extensions)

---@param path string
---@return string
local function raw_extension(path)
  return path:match "%.([^./\\]+)$" or ""
end

---@param path string
---@return string
function M.extension(path)
  return raw_extension(path):lower()
end

---@param path string
---@return boolean
function M.is_attachment(path)
  return attachment_extensions[M.extension(path)] == true
end

---@param path string
---@return "note"|"attachment"|nil
function M.kind(path)
  local ext = raw_extension(path)
  if note_extensions[ext] then
    return "note"
  elseif attachment_extensions[ext:lower()] then
    return "attachment"
  end
end

---Whether the path is a note in the given (or active) workspace, excluding templates.
---@param path string|obsidian.Path
---@param workspace? obsidian.Workspace
---@return boolean
function M.is_note(path, workspace)
  workspace = workspace or require("obsidian.workspace").current()
  local resolved = Path.new(path):resolve()
  if M.kind(resolved.filename) ~= "note" or not fs_util.is_subpath(resolved.filename, tostring(workspace.root)) then
    return false
  end
  local templates = require("obsidian.api").templates_dir(workspace)
  return templates == nil or not templates:is_parent_of(resolved)
end

return M
