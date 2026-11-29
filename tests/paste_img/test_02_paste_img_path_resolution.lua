local new_set, eq = MiniTest.new_set, MiniTest.expect.equality

local h = dofile "tests/helpers.lua"

local T, child = h.child_vault {
  pre_case = [[
    api = require "obsidian.api"
    log = require "obsidian.log"
    clipboard = require "obsidian.clipboard"
  ]],
}

local test_cases = {
  { format = "png", confirm = true, args = "", msg = "Paste aborted" },
  { format = "png", confirm = true, args = "fname", input = "ignored", name = "fname" },
  { format = "png", confirm = true, args = "", input = "user input name", name = "user input name" },
  { confirm = true, args = "", msg = "There is no image data in the clipboard" },
  { format = "png", confirm = false, args = "", name = "default name" },
}

local parametrize_data = vim.tbl_map(function(case)
  return { case }
end, test_cases)

T["paste command path resolution"] = new_set { parametrize = parametrize_data }

T["paste command path resolution"]["uses the configured name and destination"] = function(case)
  -- Run the paste_img command in an isolated child process
  local results = child.lua(
    [[
    local case = ...

    local result = {}
    Obsidian.opts.attachments.folder = "assets/imgs"
    Obsidian.opts.attachments.img_name_func = function() return "default name" end
    Obsidian.opts.attachments.confirm_img_paste = case.confirm

    log.warn = function(msg) result.warn = msg end
    log.err = function(msg) result.err = msg end
    api.input = function() return case.input end
    api.confirm = function() return "Yes" end
    clipboard.get_image_format = function() return case.format end
    clipboard.save_image = function(path, format)
      result.path = path
      result.format = format
      return true
    end

    require("obsidian.commands.paste_img") { args = case.args }
    return result
  ]],
    { case }
  )

  eq(case.msg, results.err or results.warn)
  if case.name then
    local vault_root = child.lua_get "Obsidian.dir.filename"
    local expected_path = vim.fs.joinpath(vault_root, "assets", "imgs", case.name .. "." .. case.format)
    eq(expected_path, results.path)
    eq(case.format, results.format)
  else
    eq(nil, results.path)
  end
end

return T
