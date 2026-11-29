local new_set, eq = MiniTest.new_set, MiniTest.expect.equality
local h = dofile "tests/helpers.lua"
local OS = require("obsidian.runtime").OSType

local T, child = h.child_vault()

T["image format"] = new_set {
  parametrize = {
    { OS.Darwin, {}, { "pngpaste", "-b" }, "iVBORw0KG-fake-base64-data", "png" },
    { OS.Windows, {}, { "powershell.exe", "-NoProfile", "-Command", "Get-Clipboard -Format Image" }, "Image\n", "png" },
    { OS.Linux, { XDG_SESSION_TYPE = "wayland" }, { "wl-paste", "--list-types" }, "image/png\ntext/plain", "png" },
    {
      OS.Linux,
      { XDG_SESSION_TYPE = "x11" },
      { "xclip", "-selection", "clipboard", "-o", "-t", "TARGETS" },
      "image/jpeg\napplication/pdf",
      "jpeg",
    },
    { OS.Wsl, {}, { "powershell.exe", "-NoProfile", "-Command", "Get-Clipboard -Format Image" }, "Image\n", "png" },
    { OS.Wsl, { WAYLAND_DISPLAY = "wayland-0" }, { "wl-paste", "--list-types" }, "text/uri-list\nimage/webp", "webp" },
    { OS.Linux, { XDG_SESSION_TYPE = "wayland" }, { "wl-paste", "--list-types" }, "text/uri-list" },
  },
}

T["image format"]["uses the platform clipboard and recognizes only image data"] = function(
  os_type,
  env,
  cmd,
  stdout,
  format
)
  local result = child.lua(
    [[
    local os_type, env, stdout = ...
    require("obsidian.runtime").get_os = function()
      return os_type
    end
    os.getenv = function(name)
      return env[name]
    end
    vim.fn.executable = function()
      return 1
    end
    local calls = {}
    vim.system = function(argv)
      calls[#calls + 1] = argv
      return {
        wait = function() return { code = 0, stdout = stdout } end,
      }
    end
    -- Exercise the compatibility entry point as well as the shared detector.
    local format = require("obsidian.img_paste").get_clipboard_img_type()
    return { format = format, calls = calls }
  ]],
    { os_type, env, stdout }
  )
  eq({ format = format, calls = { cmd } }, result)
end

T["reports a missing clipboard tool instead of an empty clipboard"] = function()
  local err = child.lua [[
    require("obsidian.runtime").get_os = function() return "Darwin" end
    vim.fn.executable = function() return 0 end
    vim.system = function() error("Unexpected process spawn") end
    local format, err = require("obsidian.clipboard").get_image_format()
    assert(format == nil)
    return err
  ]]
  eq("`pngpaste` was not found in PATH; it is needed to access the clipboard", err)
end

return T
