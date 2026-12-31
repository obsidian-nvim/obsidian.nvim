local picker = require "obsidian.picker"

---@param data obsidian.commands.Args
return function(data)
  picker.find_files {
    prompt_title = "Attachments",
    query = data.args ~= "" and data.args or nil,
    show_notes = false,
    show_attachments = true,
  }
end
