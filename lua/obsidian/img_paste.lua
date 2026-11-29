--- Compatibility entry points for the original image paste module.
local M = {}

M.get_clipboard_img_type = require("obsidian.clipboard").get_image_format

---@param path string|obsidian.Path
---@param image_format obsidian.paste.ImageFormat
M.paste = function(path, image_format)
  return require("obsidian.paste").paste { kind = "image", path = path, image_format = image_format }
end

return M
