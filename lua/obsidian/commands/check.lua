local Note = require "obsidian.note"
local Path = require "obsidian.path"
local log = require "obsidian.log"
local api = require "obsidian.api"

return function(data)
  if data and data.args == "links" then
    return require("obsidian.diagnostics.link_audit").run(vim.api.nvim_get_current_win())
  elseif data and data.args and data.args ~= "" then
    return log.warn "Usage: Obsidian check [links]"
  end
  local start_time = vim.uv.hrtime()
  local count = 0
  local errors = {}
  local warnings = {}
  local dir = api.resolve_workspace_dir()

  for path in api.dir(dir) do
    local relative_path = Path.new(path):vault_relative_path { strict = true }
    local ok, res = pcall(Note.from_file, path)

    if not ok then
      errors[#errors + 1] = string.format("Failed to parse note '%s': ", relative_path, res)
    elseif res.has_frontmatter == false then
      warnings[#warnings + 1] = string.format("'%s' missing frontmatter", relative_path)
    end
    count = count + 1
  end

  local runtime = math.floor((vim.uv.hrtime() - start_time) / 1000000)
  local messages = { "Checked " .. tostring(count) .. " notes in " .. runtime .. "ms" }
  local log_level = vim.log.levels.INFO

  if #warnings > 0 then
    messages[#messages + 1] = "\nThere were " .. tostring(#warnings) .. " warning(s):"
    log_level = vim.log.levels.WARN
    for _, warning in ipairs(warnings) do
      messages[#messages + 1] = "  " .. warning
    end
  end

  if #errors > 0 then
    messages[#messages + 1] = "\nThere were " .. tostring(#errors) .. " error(s):"
    for _, err in ipairs(errors) do
      messages[#messages + 1] = "  " .. err
    end
    log_level = vim.log.levels.ERROR
  end

  log.log(table.concat(messages, "\n"), log_level)
end
