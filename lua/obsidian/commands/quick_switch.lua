local picker = require "obsidian.picker"

---@param data obsidian.commands.Args
return function(data)
  picker.find_notes {
    prompt_title = "Quick Switch",
    query = data.args ~= "" and data.args or nil,
    show_unresolved = Obsidian.opts.quick_switch.show_existing_only == false,
    show_attachments = Obsidian.opts.quick_switch.show_attachments,
  }
end
