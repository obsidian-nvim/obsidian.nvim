local cache = require "obsidian.cache"
local log = require "obsidian.log"

return function()
  if not cache.is_enabled() then
    return log.warn "Cache is disabled"
  end

  cache.notes.reindex_async(function(summary)
    log.info("Rebuilt cache: %s", summary)
  end)
end
