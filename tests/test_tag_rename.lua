local Note = require "obsidian.note"
local rename = require "obsidian.tag.rename"
local yaml = require "obsidian.yaml"
local eq = MiniTest.expect.equality
local T = MiniTest.new_set()

local function transform(lines, old, new_name)
  local note = Note.from_lines(lines)
  local edits, err = rename.build_edits(note, old, new_name)
  assert(edits, err)
  local bufnr = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
  vim.lsp.util.apply_text_edits(edits, bufnr, "utf-8")
  local result = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  vim.api.nvim_buf_delete(bufnr, { force = true })
  return result
end

local function tags(lines)
  local document = require("obsidian.parse.document").parse(lines)
  local last = document:replaceable_frontmatter_range().end_row
  local value = yaml.loads(vim.list_slice(lines, 2, last - 1))
  return value.tags
end

T["merges flow list destinations and keeps unrelated duplicates"] = function()
  local lines = {
    "---",
    [[tags: [a, b, a/x, b/x, a, Other, other] # retain comment]],
    "---",
    "é🙂 #a and #b and #a/x",
  }
  local result = transform(lines, "a", "b")
  eq({ "b", "b/x", "Other", "other" }, tags(result))
  eq(true, result[2]:find("# retain comment", 1, true) ~= nil)
  eq("é🙂 #b and #b and #b/x", result[4])
end

T["keeps existing destination spelling and block-item comments"] = function()
  local result = transform({
    "---",
    "tags:",
    "  - old # preserve this comment",
    "  - New",
    "  - old/sub",
    "  - '#new/Sub' # destination",
    "  - unrelated",
    "---",
    "#old/sub",
  }, "old", "new")
  eq({ "New", "#new/Sub", "unrelated" }, tags(result))
  eq({
    "---",
    "tags:",
    "  # preserve this comment",
    "  - New",
    "  - '#new/Sub' # destination",
    "  - unrelated",
    "---",
    "#new/sub",
  }, result)
end

T["removes adjacent duplicate block entries without removing sibling data"] = function()
  local result = transform({
    "---",
    "tags:",
    "  - old",
    "  - old",
    "  - new",
    "other: keep",
    "---",
  }, "old", "new")
  eq({ "---", "tags:", "  - new", "other: keep", "---" }, result)
  eq({ "new" }, tags(result))
end

T["preserves quoted commas and nested values when removing flow entries"] = function()
  local result = transform({ "---", [=[tags: ['comma, value', a, [nested, x], 'b', a/z]]=], "---" }, "a", "b")
  eq({ "comma, value", { "nested", "x" }, "b", "b/z" }, tags(result))
end

T["keeps apostrophes in plain scalars and ignores brackets in comments"] = function()
  local result = transform({ "---", "tags: [don't, old, new] # ]", "---" }, "old", "new")
  eq({ "don't", "new" }, tags(result))
  eq(true, result[2]:find("# ]", 1, true) ~= nil)
end

T["renames scalar tags without losing quoting or treating booleans as tags"] = function()
  local quoted = transform({ "---", [[tags: '#Old/sub' # comment]], "---" }, "old", "new")
  eq({ "---", [[tags: '#new/sub' # comment]], "---" }, quoted)
  local plain = transform({ "---", "tags: old", "---" }, "old", "true")
  eq("true", tags(plain))
end

T["uses original UTF-8 bytes for case-insensitive prefixes"] = function()
  local result = transform({ "---", "tags: [Ä/Leaf, ä/leaf]", "---", "é🙂 #Ä/Leaf" }, "ä", "Fresh")
  eq({ "Fresh/Leaf" }, tags(result))
  eq("é🙂 #Fresh/Leaf", result[4])
end

T["overlapping old and new subtrees are renamed simultaneously"] = function()
  local result = transform({ "---", "tags: [a, a/b, a/b/b]", "---" }, "a", "a/b")
  eq({ "a/b", "a/b/b", "a/b/b/b" }, tags(result))
end

return T
