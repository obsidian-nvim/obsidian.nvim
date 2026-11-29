local runtime = require "obsidian.runtime"
local OS = runtime.OSType

local M = {}

---Build a native clipboard read command, or list formats when no MIME type is given.
---@param mime? string
---@return string[]?
local function native_command(mime)
  local session = os.getenv "XDG_SESSION_TYPE"
  if session == "wayland" or (session ~= "x11" and session ~= "tty" and os.getenv "WAYLAND_DISPLAY") then
    return mime and { "wl-paste", "--no-newline", "--type", mime } or { "wl-paste", "--list-types" }
  elseif session == "x11" or session == "tty" or os.getenv "DISPLAY" then
    return { "xclip", "-selection", "clipboard", "-o", "-t", mime or "TARGETS" }
  end
end

---@param os_type obsidian.runtime.OSType
---@return string
local function powershell(os_type)
  -- WSL interop can be enabled without adding the Windows PATH.
  local abs = "/mnt/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe"
  if os_type == OS.Wsl and vim.fn.executable "powershell.exe" ~= 1 and vim.uv.fs_stat(abs) then
    return abs
  end
  return "powershell.exe"
end

---@param cmd string[]
---@param opts? vim.SystemOpts
---@return vim.SystemCompleted? result
---@return string? err
local function run(cmd, opts)
  local tool = assert(cmd[1], "missing clipboard command")
  if vim.fn.executable(tool) ~= 1 then
    return nil, ("`%s` was not found in PATH; it is needed to access the clipboard"):format(tool)
  end
  local ok, result = pcall(function()
    return vim.system(cmd, opts):wait()
  end)
  if not ok then
    return nil, tostring(result)
  end
  if result.code == 0 then
    return result
  end
  return nil, vim.trim(result.stderr or "")
end

---@param cmd string[]
---@param opts? vim.SystemOpts
---@return string? stdout
---@return string? err
local function read(cmd, opts)
  local result, err = run(cmd, opts)
  local out = result and result.stdout
  return out and out ~= "" and out or nil, err
end

---@param os_type obsidian.runtime.OSType
---@return boolean
local function has_native_clipboard(os_type)
  return os_type == OS.Linux or os_type == OS.FreeBSD or os_type == OS.Wsl
end

---@return string?
M.get_html = function()
  local os_type = runtime.get_os()
  local cmd = has_native_clipboard(os_type) and native_command "text/html"
  local out = cmd and read(cmd)
  if out then
    return out
  end

  if os_type == OS.Darwin then
    local data = read { "osascript", "-e", "the clipboard as «class HTML»" }
    local hex = data and data:match "«data HTML(%x+)»"
    return hex and (hex:gsub("%x%x", function(byte)
      return string.char(assert(tonumber(byte, 16)))
    end))
  elseif os_type == OS.Windows or os_type == OS.Wsl then
    out = read { powershell(os_type), "-NoProfile", "-Command", "Get-Clipboard -TextFormatType Html" }
    -- CF_HTML wraps the HTML in a header and may mark the selected fragment.
    if out then
      return out:match "<!%-%-StartFragment%-%->(.-)<!%-%-EndFragment%-%->" or out:match "<.*"
    end
  end
end

---@type table<string, obsidian.paste.ImageFormat>
local image_formats = {
  ["image/avif"] = "avif",
  ["image/bmp"] = "bmp",
  ["image/gif"] = "gif",
  ["image/jpeg"] = "jpeg",
  ["image/jxl"] = "jxl",
  ["image/png"] = "png",
  ["image/webp"] = "webp",
}

---@return obsidian.paste.ImageFormat? format
---@return string? err
M.get_image_format = function()
  local os_type = runtime.get_os()
  if has_native_clipboard(os_type) then
    local cmd = native_command()
    if cmd then
      local types, err = read(cmd, { text = true })
      for mime in (types or ""):gmatch "%S+" do
        if image_formats[mime] then
          return image_formats[mime]
        end
      end
      if os_type ~= OS.Wsl then
        return nil, err
      end
    end
  end

  if os_type == OS.Darwin then
    local out, err = read { "pngpaste", "-b" }
    return out and vim.startswith(out, "iVBORw0KG") and "png" or nil, err
  elseif os_type == OS.Windows or os_type == OS.Wsl then
    local out, err = read { powershell(os_type), "-NoProfile", "-Command", "Get-Clipboard -Format Image" }
    return out and vim.trim(out) ~= "" and "png" or nil, err
  end
end

---Write a clipboard image without shell interpolation or newline conversion.
---@param path string
---@param format obsidian.paste.ImageFormat
---@return boolean ok
---@return string? err
M.save_image = function(path, format)
  local os_type = runtime.get_os()
  local cmd = has_native_clipboard(os_type) and native_command("image/" .. format)
  local bytes, err
  if cmd then
    bytes, err = read(cmd)
  end
  if not bytes and format == "png" then
    if os_type == OS.Darwin then
      if vim.fn.executable "convert" ~= 1 then
        local result, paste_err = run { "pngpaste", path }
        return result ~= nil, paste_err
      end
      -- Correct pngpaste's gamma when ImageMagick is available.
      bytes, err = read { "pngpaste", "-" }
      if bytes then
        bytes, err = read({ "convert", "-", "-set", "gamma", "0.4545", "png:-" }, { stdin = bytes })
      end
    elseif os_type == OS.Windows or os_type == OS.Wsl then
      if os_type == OS.Wsl then
        local windows_path, path_err = read({ "wslpath", "-w", vim.fn.fnamemodify(path, ":p") }, { text = true })
        if not windows_path then
          return false, path_err
        end
        path = vim.trim(windows_path)
      end
      local command = ("(Get-Clipboard -Format Image).Save('%s', 'png')"):format((path:gsub("'", "''")))
      local result, save_err = run { powershell(os_type), "-NoProfile", "-Command", command }
      return result ~= nil, save_err
    end
  end
  if not bytes then
    return false, err
  end

  local file, open_err = io.open(path, "wb")
  if not file then
    return false, open_err
  end
  local written, write_err = file:write(bytes)
  local closed, close_err = file:close()
  if not written or not closed then
    return false, write_err or close_err
  end
  return true
end

---@return string?
M.get_text = function()
  local text = tostring(vim.fn.getreg "+")
  return text ~= "" and text or nil
end

return M
