local Note = require "obsidian.note"
local Workspace = require "obsidian.workspace"
local async = require "obsidian.async"
local fs = require "obsidian.fs"
local log = require "obsidian.log"
local progress = require "obsidian.progress"

---@param count integer
---@param runtime integer
---@param warnings string[]
---@param errors string[]
local function report(count, runtime, warnings, errors)
  local messages = { ("Checked %d notes in %dms"):format(count, runtime) }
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

  log.log("%s", log_level, table.concat(messages, "\n"))
end

return function()
  local root = Workspace.dir()
  local start_time = vim.uv.hrtime()
  local count = 0
  local errors, warnings = {}, {}
  local cancelled = false
  local cancel_scan
  local task = progress.start("Checking vault", "Discovering notes", {
    on_cancel = function()
      cancelled = true
      if cancel_scan then
        cancel_scan()
      end
    end,
  })

  async.run(function()
    local paths, err = async.await(1, function(done)
      cancel_scan = fs.find_files_async(root, {
        type = "note",
        sort_by = false,
        on_error = function(reason)
          done(nil, reason)
        end,
      }, done)
    end)
    assert(paths, err)
    cancel_scan = nil

    count = #paths
    task:each(paths, "notes", function(path)
      local relative_path = vim.fs.relpath(root, path) or path
      local ok, res = pcall(Note.get, path, { disk_only = true })
      if not ok then
        errors[#errors + 1] = ("Failed to parse note '%s': %s"):format(relative_path, res)
      elseif res.has_frontmatter == false then
        warnings[#warnings + 1] = ("'%s' missing frontmatter"):format(relative_path)
      end
    end)
  end, function(err)
    if cancelled then
      return
    elseif err then
      task:finish("failed", "Check failed")
      return log.err("Vault check failed: %s", err)
    end
    task:finish(#errors > 0 and "failed" or "success", ("Checked %d notes"):format(count))
    report(count, math.floor((vim.uv.hrtime() - start_time) / 1000000), warnings, errors)
  end)
end
