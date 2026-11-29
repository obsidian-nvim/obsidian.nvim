local new_set, eq = MiniTest.new_set, MiniTest.expect.equality
local defuddle = require "obsidian.paste.backends.defuddle"
local html = require "obsidian.html"
local url = require "obsidian.url"

local T = new_set()

T["reads the title from Defuddle frontmatter"] = function()
  local markdown = [[---
title: "Example Domain"
source: "https://example.com"
---

Body text.]]
  eq("Example Domain", defuddle.title_from_markdown(markdown))
end

T["prefers social metadata in HTML titles"] = function()
  local page = [[
<html><head>
<title>Fallback &amp; Title</title>
<meta content="OG &amp; Title" property="og:title">
</head></html>]]
  eq("OG & Title", html.title_from_html(page))
end

T["uses a readable slug as the fallback title"] = function()
  eq("My Cool Post", url.fallback_title_from_url "https://example.com/blog/my-cool-post.html?utm=1")
  eq("Café", url.fallback_title_from_url "https://example.com/caf%C3%A9")
end

T["parses only single bare URLs"] = function()
  eq("https://example.com/a", url.bare "  https://example.com/a\n")
  eq("http://example.com", url.bare "http://example.com")
  eq(nil, url.bare "not a url")
  eq(nil, url.bare "see https://example.com please")
  eq(nil, url.bare(nil))
end

T["escapes Markdown link labels and destinations"] = function()
  eq("[A \\[title\\]](https://example.com/a\\)b)", url.format_markdown_link("https://example.com/a)b", "A [title]"))
end

local cases = {
  { "See https://example.com/page).", 8, "https://example.com/page" },
  { "See [old](https://example.com/page) now", 6, "[old](https://example.com/page)" },
  { "See <https://example.com/page> now", 7, "<https://example.com/page>" },
  { "See [https://example.com/page](Local.md)", 8 },
  { "See `https://example.com/page` in code", 8 },
}
T["URL at position"] = new_set { parametrize = cases }
T["URL at position"]["uses the parsed reference range when present"] = function(line, col, text)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { line })
  local found = url.at_cursor(buf, { line = 0, character = col })
  vim.api.nvim_buf_delete(buf, { force = true })
  if text then
    assert(found, "expected a remote URL at the requested position")
    eq("https://example.com/page", found.url)
    eq(text, found.text)
    eq(
      { 0, 4, 0, 4 + #text },
      { found.range.start_row, found.range.start_col, found.range.end_row, found.range.end_col }
    )
  else
    eq(nil, found)
  end
end

return T
