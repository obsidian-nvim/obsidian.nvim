local obsidian = require "obsidian"

---@param data obsidian.commands.Args
return function(data)
  local selection = data.range > 0 and obsidian.api.get_visual_selection() or nil
  obsidian.actions.link_new(data.args, selection)
end
