local h = dofile "tests/helpers.lua"
local T, child = h.child_vault()
local eq = MiniTest.expect.equality

local function setup(line)
  local files = h.mock_vault_contents(child.Obsidian.dir, { ["source.md"] = line })
  child.cmd("edit " .. vim.fn.fnameescape(files["source.md"]))
  child.lua [[
    vim.b.obsidian_buffer = true
    _G.completions = {}
    _G.native_completion_get = vim.lsp.completion.get
    vim.lsp.completion.get = function()
      table.insert(_G.completions, { mode = vim.fn.mode(), cursor = vim.api.nvim_win_get_cursor(0) })
    end
    vim.keymap.set({ "n", "x" }, "<F4>", function() require("obsidian.actions").link_inline() end)
  ]]
end

local function check(line, col)
  h.child_wait(child, "return #_G.completions == 1")
  eq(line, child.api.nvim_get_current_line())
  eq({ 1, col }, child.api.nvim_win_get_cursor(0))
  eq({ { mode = "i", cursor = { 1, col } } }, child.lua_get "_G.completions")
end

T["inserts an empty link on whitespace"] = function()
  setup "hello world"
  child.api.nvim_win_set_cursor(0, { 1, 5 })
  child.type_keys "<F4>"
  check("hello[[]] world", 7)
end

T["inserts an empty link on an empty line"] = function()
  setup ""
  child.type_keys "<F4>"
  check("[[]]", 2)
end

T["wraps the word under the cursor"] = function()
  setup "hello world!"
  child.api.nvim_win_set_cursor(0, { 1, 7 })
  child.type_keys "<F4>"
  check("hello [[world]]!", 13)
end

T["wraps a visual selection ending in UTF-8"] = function()
  setup "before café after"
  child.api.nvim_win_set_cursor(0, { 1, 7 })
  child.type_keys("v", "3l", "<F4>")
  check("before [[café]] after", 14)
end

T["works from insert mode"] = function()
  setup "a !"
  child.api.nvim_win_set_cursor(0, { 1, 1 })
  child.lua [[vim.keymap.set("i", "<F4>", function() require("obsidian.actions").link_inline() end)]]
  child.type_keys("i", "<F4>")
  check("a[[]] !", 3)
end

T["wraps an explicit range"] = function()
  setup "hello world!"
  child.lua [[
    vim.keymap.set("n", "<F5>", function()
      require("obsidian.actions").link_inline({
        start = { line = 0, character = 0 }, ["end"] = { line = 0, character = 5 },
      }, 0)
    end)
  ]]
  child.type_keys "<F5>"
  check("[[hello]] world!", 7)
end

T["uses blink when enabled"] = function()
  setup "word"
  child.lua [[
    package.loaded["blink.cmp"] = {
      is_enabled = function() return true end,
      show = function(opts) _G.blink_options = opts; vim.lsp.completion.get() end,
    }
  ]]
  child.type_keys "<F4>"
  check("[[word]]", 6)
  eq({ providers = { "lsp" } }, child.lua_get "_G.blink_options")
end

T["falls back to nvim-cmp when blink is disabled"] = function()
  setup "word"
  child.lua [[
    package.loaded["blink.cmp"] = { is_enabled = function() return false end }
    package.loaded.cmp = { complete = function(opts) _G.cmp_options = opts; vim.lsp.completion.get() end }
  ]]
  child.type_keys "<F4>"
  check("[[word]]", 6)
  eq({ config = { sources = { { name = "nvim_lsp" } } } }, child.lua_get "_G.cmp_options")
end

T["uses nvim-cmp when loaded"] = function()
  setup "word"
  child.lua [[
    package.loaded.cmp = { complete = function(opts) _G.cmp_options = opts; vim.lsp.completion.get() end }
  ]]
  child.type_keys "<F4>"
  check("[[word]]", 6)
  eq({ config = { sources = { { name = "nvim_lsp" } } } }, child.lua_get "_G.cmp_options")
end

T["requests native LSP completion inside an empty link"] = function()
  setup ""
  h.mock_vault_contents(child.Obsidian.dir, { ["target.md"] = "# Target" })
  h.child_wait_for_lsp_client(child, "obsidian-ls")
  child.lua [[
    Obsidian.opts.completion.min_chars = 0
    vim.lsp.completion.get = _G.native_completion_get
    local client = assert(vim.lsp.get_clients({ bufnr = 0, name = "obsidian-ls" })[1])
    vim.lsp.completion.enable(true, client.id, 0)
    vim.opt.completeopt = "menuone,noselect"
  ]]
  child.type_keys "<F4>"
  h.child_wait(
    child,
    [[
    return vim.iter(vim.fn.complete_info({ "items" }).items):any(function(item)
      return item.word:find("target", 1, true) ~= nil
    end)
  ]]
  )
  eq("[[]]", child.api.nvim_get_current_line())
  eq({ 1, 2 }, child.api.nvim_win_get_cursor(0))
end

T["refreshes native inlay hints after adding brackets"] = function()
  setup "target and target"
  h.mock_vault_contents(child.Obsidian.dir, { ["target.md"] = "# Target" })
  h.child_setup_cache(child)
  h.child_wait_for_lsp_client(child, "obsidian-ls")
  child.lua [[vim.lsp.inlay_hint.enable(true, { bufnr = 0 })]]
  h.child_wait(child, [[return #vim.lsp.inlay_hint.get { bufnr = 0 } == 4]], { desc = "initial hints" })
  child.type_keys "<F4>"
  h.child_wait(child, [[return #_G.completions == 1]])
  h.child_wait(child, [[return #vim.lsp.inlay_hint.get { bufnr = 0 } == 2]], { desc = "neighboring hints" })
  eq("[[target]] and target", child.api.nvim_get_current_line())
  eq({ 1, 8 }, child.api.nvim_win_get_cursor(0))
  eq(
    { 15, 21 },
    child.lua_get [[
    vim.tbl_map(function(item) return item.inlay_hint.position.character end, vim.lsp.inlay_hint.get { bufnr = 0 })
  ]]
  )
end

T["rejects multiline selections"] = function()
  setup "first\nsecond"
  child.lua [[require("obsidian.log").err = function(message) _G.link_error = message end]]
  child.type_keys("V", "j", "<F4>")
  eq({ "first", "second" }, child.api.nvim_buf_get_lines(0, 0, -1, false))
  eq("Only in-line visual selections allowed", child.lua_get "_G.link_error")
  eq({}, child.lua_get "_G.completions")
end

T["rejects blockwise selections"] = function()
  setup "first\nsecond"
  child.lua [[require("obsidian.log").err = function(message) _G.link_error = message end]]
  child.type_keys("<C-v>", "j", "<F4>")
  eq({ "first", "second" }, child.api.nvim_buf_get_lines(0, 0, -1, false))
  eq("Blockwise selections are not supported", child.lua_get "_G.link_error")
end

return T
