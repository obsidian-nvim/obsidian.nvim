return function()
  local daily = require "obsidian.daily"
  daily.open(daily.yesterday())
end
