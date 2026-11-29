---@param data obsidian.commands.Args
return function(data)
  return require("obsidian.paste").paste { kind = "image", name = data.args }
end
