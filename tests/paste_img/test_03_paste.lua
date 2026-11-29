local new_set, eq = MiniTest.new_set, MiniTest.expect.equality
local h = dofile "tests/helpers.lua"
local OS = require("obsidian.runtime").OSType
local T, child = h.child_vault()

T["image saving"] = new_set {
  parametrize = {
    { OS.Linux, "wayland", "png", { { "wl-paste", "--no-newline", "--type", "image/png" } }, true },
    { OS.Linux, "x11", "jpeg", { { "xclip", "-selection", "clipboard", "-o", "-t", "image/jpeg" } }, true },
    { OS.Darwin, "", "png", { { "pngpaste", "-" }, { "convert", "-", "-set", "gamma", "0.4545", "png:-" } }, true },
    { OS.Darwin, "", "png", { { "pngpaste", "$path" } } },
    {
      OS.Windows,
      "",
      "png",
      { { "powershell.exe", "-NoProfile", "-Command", "(Get-Clipboard -Format Image).Save('$quoted_path', 'png')" } },
    },
  },
}

T["image saving"]["uses argv and preserves binary image data"] = function(os_type, display, format, expected, writes)
  local result = child.lua(
    [[
    local os_type, display, format, convert = ...
    require("obsidian.runtime").get_os = function() return os_type end
    os.getenv = function(name) return name == "XDG_SESSION_TYPE" and display or nil end
    -- Stub the external commands, not the file write.
    vim.fn.executable = function(tool) return (tool ~= "convert" or convert) and 1 or 0 end
    local commands, bytes = {}, "test\0\r\nimage"
    vim.system = function(argv, opts)
      commands[#commands + 1] = argv
      if argv[1] == "convert" then
        assert(opts.stdin == bytes)
      end
      return { wait = function() return { code = 0, stdout = bytes } end }
    end
    Obsidian.opts.attachments.confirm_img_paste = false
    local path = vim.fn.tempname() .. " it's an image." .. format
    require("obsidian.img_paste").paste(path, format)
    local fd = io.open(path, "rb")
    local saved = fd and fd:read("*a")
    if fd then fd:close() end
    vim.fn.delete(path)
    return { commands = commands, saved = saved, path = path }
  ]],
    { os_type, display, format, writes == true and os_type == OS.Darwin }
  )
  for _, cmd in ipairs(expected) do
    for i, arg in ipairs(cmd) do
      cmd[i] = arg
        :gsub("%$quoted_path", function()
          return (result.path:gsub("'", "''"))
        end)
        :gsub("%$path", function()
          return result.path
        end)
    end
  end
  eq(expected, result.commands)
  eq(writes and "test\0\r\nimage" or nil, result.saved)
end

T["invalid or cancelled image paste never writes"] = function()
  local results = child.lua [[
    local api = require "obsidian.api"
    local clipboard = require "obsidian.clipboard"
    local log = require "obsidian.log"
    local img = require "obsidian.img_paste"
    local messages = {}
    log.err = function(msg, ...) messages[#messages + 1] = msg:format(...) end
    log.warn = function(msg) messages[#messages + 1] = msg end
    clipboard.save_image = function() error "Unexpected clipboard write" end
    api.confirm = function() return nil end
    Obsidian.opts.attachments.confirm_img_paste = true
    img.paste("meow.jpg", "png")
    img.paste("meow.png", "png")
    return messages
  ]]
  eq({ "invalid suffix for image name '.jpg', must be '.png'", "Paste aborted" }, results)
end

return T
