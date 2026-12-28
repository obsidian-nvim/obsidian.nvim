local Path = require "obsidian.path"
local log = require "obsidian.log"
local runtime = require "obsidian.runtime"
local api = require "obsidian.api"
local util = require "obsidian.util"

local M = {}

---@alias obsidian.ImageType obsidian.img_paste.ImageType
---@alias obsidian.img_paste.ImageType "avif"|"bmp"|"gif"|"jpeg"|"jxl"|"png"|"webp"

local img_types = {
  ["image/jpeg"] = "jpeg",
  ["image/jxl"] = "jxl",
  ["image/png"] = "png",
  ["image/avif"] = "avif",
  ["image/webp"] = "webp",
  ["image/bmp"] = "bmp",
  ["image/gif"] = "gif",
}

-- Image pasting adapted from https://github.com/ekickx/clipboard-image.nvim

---@param this_os obsidian.runtime.OSType
---@return string|?
local function get_clip_check_command(this_os)
  local check_cmd
  if this_os == runtime.OSType.Linux or this_os == runtime.OSType.FreeBSD then
    local display_server = os.getenv "XDG_SESSION_TYPE"
    if display_server == "x11" or display_server == "tty" then
      check_cmd = "xclip -selection clipboard -o -t TARGETS"
    elseif display_server == "wayland" then
      check_cmd = "wl-paste --list-types"
    end
  elseif this_os == runtime.OSType.Darwin then
    check_cmd = "pngpaste -b 2>&1"
  elseif this_os == runtime.OSType.Windows or this_os == runtime.OSType.Wsl then
    check_cmd = 'powershell.exe "Get-Clipboard -Format Image"'
  end
  return check_cmd
end

---@param content string[]
---@return obsidian.img_paste.ImageType?
local function get_image_type(content)
  for _, line in ipairs(content) do
    if img_types[line] ~= nil then
      return img_types[line]
    end
  end
  return nil
end

--- Get the type of image on the clipboard.
---
---@return obsidian.img_paste.ImageType?
---@return string? err set when the clipboard tool is not installed
function M.get_clipboard_img_type()
  local this_os = runtime.get_os()
  local check_cmd = get_clip_check_command(this_os)
  if not check_cmd then
    error("image saving not implemented for OS '" .. this_os .. "'")
  end
  local tool = check_cmd:match "^%S+" or check_cmd
  if vim.fn.executable(tool) ~= 1 then
    return nil, string.format("`%s` was not found in PATH; it is needed to read images from the clipboard", tool)
  end
  local result_string = vim.fn.system(check_cmd)
  local content = vim.split(result_string, "\n")

  -- See: [Data URI scheme](https://en.wikipedia.org/wiki/Data_URI_scheme)
  if this_os == runtime.OSType.Linux or this_os == runtime.OSType.FreeBSD then
    if vim.tbl_contains(content, "text/uri-list") then
      local display_server = os.getenv "XDG_SESSION_TYPE"
      local success = nil
      if display_server == "x11" or display_server == "tty" then
        -- Gets the file path from the clipboard uri-list, as well as the mime-type
        -- and copies the file content to the clipboard, with the correct target type (=mime type)
        local cmd = [[
          f=$(xclip -o -sel c -t text/uri-list | sed 's|file://||' | head -n1 | tr -d '\r\n') && \
          [ -f "$f" ] && \
          m=$(xdg-mime query filetype "$f") && \
          xclip -i "$f" -sel c -t "$m"
        ]]
        success = os.execute(cmd)
      else
        -- Gets the file path from the clipboard uri-list and copies the file content to the clipboard.
        -- Note: wl-copy sets the correct target type on its own (in contrast to xclip).
        success =
          os.execute "wl-paste --type text/uri-list | sed 's|file://||' | head -n1 | tr -d '[:space:]' | xargs -I{} sh -c 'wl-copy < \"$1\"' _ {}"
      end
      if success == 0 then
        -- Re-check for image type after potential conversion
        result_string = vim.fn.system(check_cmd)
        content = vim.split(result_string, "\n")
        return get_image_type(content)
      end
    else
      return get_image_type(content)
    end

  -- Code for non-Linux Operating systems (only supports png)
  elseif this_os == runtime.OSType.Darwin then
    local first_line = content[1] or ""
    local is_img = string.sub(first_line, 1, 9) == "iVBORw0KG" -- Magic png number in base64
    if is_img then
      return "png"
    end
  elseif this_os == runtime.OSType.Windows or this_os == runtime.OSType.Wsl then
    local is_img = content ~= nil
    if is_img then
      return "png"
    end
  else
    error("image saving not implemented for OS '" .. this_os .. "'")
  end
  return nil
end

--- TODO: refactor Windows with run_job?

--- Save image from clipboard to `path`.
---@param path string
---@param img_type obsidian.img_paste.ImageType
---
---@return boolean|? result
local function save_clipboard_image(path, img_type)
  local this_os = runtime.get_os()

  if this_os == runtime.OSType.Linux or this_os == runtime.OSType.FreeBSD then
    local mime_type = "image/" .. img_type
    local cmd
    local display_server = os.getenv "XDG_SESSION_TYPE"
    if display_server == "x11" or display_server == "tty" then
      cmd = string.format("xclip -selection clipboard -t %s -o > '%s'", mime_type, path)
      return vim.system({ "bash", "-c", cmd }):wait() ~= 0
    elseif display_server == "wayland" then
      cmd = string.format("wl-paste --no-newline --type %s > %s", mime_type, vim.fn.shellescape(path))
      return vim.system({ "bash", "-c", cmd }):wait() ~= 0
    end
  elseif this_os == runtime.OSType.Windows or this_os == runtime.OSType.Wsl then
    local cmd = 'powershell.exe -c "'
      .. string.format("(get-clipboard -format image).save('%s', 'png')", string.gsub(path, "/", "\\"))
      .. '"'
    local ret = os.execute(cmd) -- TODO:
    return ret == true or ret == 0
  elseif this_os == runtime.OSType.Darwin then
    -- issue: https://github.com/jcsalterego/pngpaste/issues/16#issuecomment-2643724380
    if vim.fn.executable "convert" == 1 then
      local cmd = string.format("pngpaste - | convert - -set gamma 0.4545 - > %s", vim.fn.shellescape(path))
      return vim.system({ "bash", "-c", cmd }):wait().code == 0
    end
    return vim.system({ "pngpaste", path }):wait().code == 0
  else
    error("image saving not implemented for OS '" .. this_os .. "'")
  end
end

-- TODO: use attachment.add, deprecate img_text_func and etc

--- @param path string|obsidian.Path image_path The absolute path to the image file.
M.paste = function(path, img_type)
  if util.contains_invalid_characters(path) then
    log.warn "Links will not work with file names containing any of these characters in Obsidian: # ^ [ ] |"
  end

  path = Path.new(path)

  -- If there is no suffix provided, append it
  if not path.suffix then
    ---@diagnostic disable-next-line: cast-local-type
    path = path:with_suffix("." .. img_type)

  -- If user appends their own suffix, check if it is valid based on img_type
  elseif not (path.suffix == "." .. img_type or (img_type == "jpeg" and path.suffix == ".jpg")) then
    local expected_suffix = (img_type == "jpeg") and ".jpeg' or '.jpg" or "." .. img_type
    return log.err("invalid suffix for image name '%s', must be '%s'", path.suffix, expected_suffix)
  end

  if Obsidian.opts.attachments.confirm_img_paste then
    local choice = api.confirm("Saving image to '" .. tostring(path) .. "'. Do you want to continue?")
    if choice ~= "Yes" then
      return log.warn "Paste aborted"
    end
  end

  -- Ensure parent directory exists.
  assert(path:parent()):mkdir { exist_ok = true, parents = true }

  -- Paste image.
  local result = save_clipboard_image(tostring(path), img_type)
  if result == false then
    log.err "Failed to save image"
    return
  end

  local img_text_func = Obsidian.opts.attachments.img_text_func
  ---@cast img_text_func -nil
  local img_text = img_text_func(path)
  vim.api.nvim_put({ img_text }, "c", true, false)
end

return M
