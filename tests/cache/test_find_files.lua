local new_set, eq = MiniTest.new_set, MiniTest.expect.equality
local h = dofile "tests/helpers.lua"
local Path = require "obsidian.path"
local picker = require "obsidian.picker"

local T = new_set {}

T["find_files applies initial query case-insensitively"] = function()
  local dir = Path.temp { suffix = "-obsidian-picker" }
  dir:mkdir { parents = true }
  dir = dir:resolve { strict = true }
  h.write("# Agenda", dir / "Agenda.md")
  h.write("# Other", dir / "Other.md")
  require("obsidian").setup { legacy_commands = false, workspaces = { { path = dir } } }

  local cache = require "obsidian.cache"
  cache.setup { enabled = true, backend = "memory" }
  vim.wait(1000, function()
    return cache.is_ready()
  end)

  local picked_values
  local picked_opts
  local mapped
  local original_select = picker.select
  picker.select = function(values, opts)
    picked_values = values
    picked_opts = opts
  end

  eq(
    true,
    require("obsidian.picker.references").find_files {
      query = "agenda",
      selection_mappings = {
        ["<C-l>"] = {
          desc = "map",
          callback = function(path)
            mapped = path
          end,
        },
      },
    }
  )
  picked_opts.selection_mappings["<C-l>"].callback(picked_values[1])

  picker.select = original_select

  eq(1, #picked_values)
  eq("Agenda", picked_values[1].text)
  eq(true, picked_opts.allow_multiple)
  eq(nil, picked_opts.query)
  eq(tostring(dir / "Agenda.md"), mapped.filename)
  local preview = picked_opts.preview_item(picked_values[1])
  eq({ "# Agenda" }, vim.api.nvim_buf_get_lines(preview.buf, 0, -1, false))
  vim.api.nvim_buf_delete(preview.buf, { force = true })
end

return T
