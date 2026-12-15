local eq = MiniTest.expect.equality

local T = MiniTest.new_set()

T["moved Lua helpers retain compatibility aliases"] = function()
  local api = require "obsidian.api"
  local runtime = require "obsidian.runtime"
  local actions = require "obsidian.actions"
  local commands = require "obsidian.commands"

  eq(runtime.OSType, api.OSType)
  eq(runtime.get_os(), api.get_os())
  eq("function", type(api.docs_dir))
  eq("function", type(api.get_plugin_info))
  eq("function", type(require("obsidian.util").write_file))
  eq("function", type(require("obsidian.util.fs").atomic_write))
  eq("function", type(actions.footnote_new))
  eq("function", type(actions.block_reference_new))
  eq("function", type(actions.link_suggestion))
  eq("function", type(actions.write_note))
  eq("function", type(commands.help_complete))
  eq("function", type(commands.note_complete))
end

T["compat.list_unique delegates to the supported Neovim helper"] = function()
  local values = { "a", "b", "a" }
  eq({ "a", "b" }, require("obsidian.compat").list_unique(values))
  eq(values, { "a", "b" })
end

T["util.write_file forwards to binary-safe filesystem writes"] = function()
  local path = vim.fn.tempname()
  require("obsidian.util").write_file(path, "a\r\nb\n")
  eq("a\r\nb\n", assert(require("obsidian.fs").read_file(path)))
  vim.uv.fs_unlink(path)
end

T["util.fs.atomic_write forwards to the filesystem module"] = function()
  local path = vim.fn.tempname()
  require("obsidian.util.fs").atomic_write(path, "a\r\nb\n")
  eq("a\r\nb\n", assert(require("obsidian.fs").read_file(path)))
  vim.uv.fs_unlink(path)
end

T["block reference alias converts LSP ranges and preserves early exits"] = function()
  local actions = require "obsidian.actions"
  eq(nil, actions.block_reference_new())
  eq(nil, actions.block_reference_new { source_bufnr = -1 })
  local bufnr = vim.api.nvim_create_buf(false, true)
  local block = require "obsidian.block"
  local original = block.create_reference
  local received
  block.create_reference = function(opts)
    received = opts
  end
  local ok, err = xpcall(function()
    actions.block_reference_new {
      source_bufnr = bufnr,
      target_range = { start = { line = 1, character = 2 }, ["end"] = { line = 3, character = 4 } },
      source_range = { start = { line = 5, character = 6 }, ["end"] = { line = 7, character = 8 } },
    }
  end, debug.traceback)
  block.create_reference = original
  vim.api.nvim_buf_delete(bufnr, { force = true })
  if not ok then
    error(err, 0)
  end
  eq({ 1, 2, 3, 4 }, {
    received.target_range.start_row,
    received.target_range.start_col,
    received.target_range.end_row,
    received.target_range.end_col,
  })
  eq({ 5, 6, 7, 8 }, {
    received.source_range.start_row,
    received.source_range.start_col,
    received.source_range.end_row,
    received.source_range.end_col,
  })
end

return T
