local h = dofile "tests/helpers.lua"
local new_set, eq = MiniTest.new_set, MiniTest.expect.equality
local T, child = h.child_vault()

T["find_links"] = new_set()

T["find_links"]["should find all links in a file"] = function()
  local root = child.lua_get [[tostring(Obsidian.dir)]]
  local filepath = vim.fs.joinpath(root, "test.md")
  local file = [==[
[[link]]
  https://neovim.io <- barelinks should not work
]==]
  vim.fn.writefile(vim.split(file, "\n"), filepath)
  child.lua [[
local search = require"obsidian.search"
local note = require"obsidian.note".from_file(tostring(Obsidian.dir / "test.md"))
_G.res = search.find_links(note, {})
  ]]
  local res = child.lua_get [[res]]

  eq({
    {
      ["end"] = 7,
      line = 1,
      link = "[[link]]",
      start = 0,
    },
  }, res)
end

T["find_links"]["should find links in frontmatter"] = function()
  local root = child.lua_get [[tostring(Obsidian.dir)]]
  local filepath = vim.fs.joinpath(root, "frontmatter.md")
  vim.fn.writefile({ "---", 'related: "[[Target]]"', "---" }, filepath)
  child.lua [[
local search = require"obsidian.search"
local note = require"obsidian.note".from_file(tostring(Obsidian.dir / "frontmatter.md"))
_G.res = search.find_links(note)
  ]]

  eq({
    {
      ["end"] = 19,
      line = 2,
      link = "[[Target]]",
      start = 10,
    },
  }, child.lua_get [[res]])
end

T["search defaults do not mutate reusable options"] = function()
  h.mock_vault_contents(child.Obsidian.dir, { ["Topic.md"] = "# Topic" })
  child.lua [[
    local search = require "obsidian.search"
    local opts = { notes = { collect_sections = true } }
    local before = vim.deepcopy(opts)
    local note = assert(search.resolve_note("Topic", opts)[1])
    assert(note.sections and vim.deep_equal(before, opts))
    assert(search.find_notes("Topic", opts)[1].sections and vim.deep_equal(before, opts))
    local other = {}
    search.find_tags("topic", other)
    note:backlinks(other)
    assert(vim.tbl_isempty(other))
  ]]
end

T["resolve_note"] = new_set()

T["resolve_note"]["looks beside the source only with an explicit buf_dir"] = function()
  local files = h.mock_vault_contents(child.Obsidian.dir, {
    ["Topic.md"] = "# Root",
    ["sub/Topic.md"] = "# Sibling",
    ["sub/Source.md"] = "[[Topic]]",
  })
  child.lua [[
    function resolved(opts)
      local paths = {}
      for _, note in ipairs(require("obsidian.search").resolve_note("Topic", opts)) do
        paths[#paths + 1] = note.path:vault_relative_path()
      end
      table.sort(paths)
      return paths
    end
  ]]
  child.cmd("edit " .. files["sub/Source.md"])
  child.cmd("lcd " .. vim.fn.fnameescape(vim.fs.dirname(files["sub/Source.md"])))
  eq({ "Topic.md" }, child.lua_get "resolved()")
  eq({ "Topic.md" }, child.lua_get "resolved({ dir = Obsidian.dir })")
  child.cmd "enew!"
  eq({ "Topic.md" }, child.lua_get "resolved()")
  eq({ "Topic.md", "sub/Topic.md" }, child.lua_get [[resolved({ buf_dir = Obsidian.dir / "sub" })]])
end

return T
