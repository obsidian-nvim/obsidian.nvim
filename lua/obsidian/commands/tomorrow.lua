return function()
  local daily = require "obsidian.daily"
  daily.open(daily.tomorrow())
end
