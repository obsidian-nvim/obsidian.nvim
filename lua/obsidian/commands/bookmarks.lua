local Bookmarks = require "obsidian.bookmarks"
local fs = require "obsidian.fs"

return function()
  local fp = Bookmarks.resolve_bookmark_file()
  if not fp then
    return
  end

  local src = assert(fs.read_file(fp))

  local entries = Bookmarks.parse(src)
  Bookmarks.pick(entries)
end
