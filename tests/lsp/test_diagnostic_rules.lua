local T = MiniTest.new_set()
local eq = MiniTest.expect.equality
local builtin = require "obsidian.diagnostics.rules"

-- Exercise the same shared snapshot and UTF-8 report that a document pull uses.
local function check(lines, extra)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  local rules = vim.tbl_extend("force", require("obsidian.config.default").diagnostics.rules, extra or {})
  local items = require("obsidian.diagnostics").collect(buf, rules)
  vim.api.nvim_buf_delete(buf, { force = true })
  local out = {}
  for _, item in ipairs(items) do
    local s, e = item.range.start, item.range["end"]
    table.insert(out, { item.code, s.line + 1, lines[s.line + 1]:sub(s.character + 1, e.character) })
  end
  return out
end

T["property diagnostics use parsed root keys and literal value spans"] = function()
  eq(
    {
      { "deprecated_property", 2, "cssclass" },
      { "duplicate_property", 9, "title" },
      { "property_list", 3, "aliases" },
      { "unquoted_property_link", 7, "[[Paper]]" },
    },
    check {
      "---",
      "cssclass: page",
      "aliases: A",
      "nested:",
      "  title: inner",
      "title: one",
      "link: [[Paper]] # comment",
      "good: '[[Paper]]'",
      "title: two",
      "---",
    }
  )
  eq({}, check { "---", "description: |", "  title: x", "  title: y", "title: z", "tags: []", "aliases:", "---" })
  -- Strict loads must still fail; diagnostics use a tolerant top-level inspector.
  eq(
    false,
    pcall(function()
      require("obsidian.yaml.parser").loads { "a: 1", "a: 2" }
    end)
  )
end

T["tags distinguish invalid property values from ordinary prose and preserve Unicode"] = function()
  eq(
    {
      { "malformed_tag", 2, "1984" },
      { "malformed_tag", 2, "'two words'" },
      { "malformed_tag", 2, "tag.name" },
      { "malformed_tag", 2, "a//b" },
      { "malformed_tag", 2, "false" },
      { "malformed_tag", 4, "#bad//child" },
    },
    check {
      "---",
      "tags: [1984, 'two words', tag.name, a//b, false, 'true', 工程/🎨, 1e3, 2025-01, '#valid']",
      "---",
      "猫 #bad//child issue #1984 and #good! #fff",
      "`#bad//child` [[tag #x//y]] \\#a//b",
      "%% #a//b %%",
      "```md",
      "#bad//tag",
      "```",
      "[label #a//b](https://example.org/#c//d)",
    }
  )
  eq({ { "malformed_tag", 3, "#food" } }, check { "---", "tags:", "  - #food", "  - # an actual comment", "---" })
  eq(
    { { "numeric_inline_tag", 1, "#1984" } },
    check({ "see #1984 and #y1984" }, { numeric_inline_tag = builtin.numeric_inline_tag })
  )
end

T["fragment resolution respects navigation, source spans, aliases and search syntax"] = function()
  eq(
    {
      { "invalid_block_id", 5, "^bad_id" },
      { "invalid_block_id", 7, "[[Other#^bad_id]]" },
      { "local_fragment", 8, "#Missing" },
      { "local_fragment", 8, "#^absent" },
    },
    check {
      "# A heading",
      "## Child",
      "Setext",
      "======",
      "Broken ^bad_id",
      "Real ^good-id",
      "[[Other#^bad_id]] [[## search]] [[^^search]] [[Future note]]",
      "猫 ![[#Missing|display]] [#not-the-target](#^absent)",
      "[[#A heading#Child]] [go](#A%20heading) [[#^good-id]] [[#Setext]]",
      "`[[#Not real]]` \\[[#Literal]] %% [[#Unknown]] %%",
      '[go](#Setext "tooltip")',
    }
  )
end

T["unterminated markup requires evidence of a block"] = function()
  eq({ { "unclosed_frontmatter", 1, "---" } }, check { "---", "tags: [draft]", "Body" })
  eq({}, check { "---", "This is prose." })
  eq({ { "unclosed_comment", 2, "%%" } }, check { "Para", "%% hidden", "rest" })
  eq({}, check { "%%", "closed", "%%", "```", "%%", "```" })
end

T["undefined footnotes are opt-in and resolved against the whole note"] = function()
  local text =
    { "Use [^later], then [^absent].", "[^later]: known", "^[inline] `[^example]` \\[^literal]", "[^link](url)" }
  eq({}, check(text))
  eq({ { "undefined_footnote", 1, "[^absent]" } }, check(text, { undefined_footnote = builtin.undefined_footnote }))
end

return T
