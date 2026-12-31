local parse = require("obsidian.slides.parse").parse

local eq, new_set = MiniTest.expect.equality, MiniTest.new_set

local T = new_set()

T["should parse an empty file"] = function()
  local slides = parse { "" }

  eq({
    {
      title = "",
      body = {},
    },
  }, slides)
end

T["should parse a file with one slide"] = function()
  eq(
    {
      {
        title = "# This is the first slide",
        body = { "This is the body" },
      },
    },
    parse {
      "# This is the first slide",
      "This is the body",
    }
  )
end

T["should parse one slide with a fenced code block"] = function()
  local slides = parse {
    "# This is the first slide",
    "This is the body",
    "```lua",
    "print('hi')",
    "```",
  }

  -- Should only have one slide
  eq(1, #slides)

  local slide = slides[1]
  eq("# This is the first slide", slide.title)
  eq({
    "This is the body",
    "```lua",
    "print('hi')",
    "```",
  }, slide.body)
end

T["should use stop comment to stop slides"] = function()
  local slides = parse {
    "# This is the first slide",
    "This is the body",
    "---",
    "This is the middle line",
    "---",
    "This is the final line",
  }

  -- Should only have two slides (even though only one separator)
  eq(3, #slides)

  local slide = slides[1]
  eq("# This is the first slide", slide.title)
  eq("This is the body", slide.body[1])

  slide = slides[2]
  eq("", slide.title)
  eq("This is the middle line", slide.body[1])

  slide = slides[3]
  eq("", slide.title)
  eq("This is the final line", slide.body[1])
end

T["should use ignore comments"] = function()
  local slides = parse {
    "# This is the first slide",
    "%%This is a comment%%",
    "This is the body",
    "---",
    "This is the final line",
  }

  eq(2, #slides)

  local slide = slides[1]
  eq("# This is the first slide", slide.title)
  eq({ "This is the body" }, slide.body)

  slide = slides[2]
  eq("", slide.title)
  eq({ "This is the final line" }, slide.body)
end

T["should append referenced footnotes to each slide"] = function()
  local slides = parse {
    "# First",
    "Alpha[^1]",
    "---",
    "# Second",
    "Beta[^2] and [^1]",
    "",
    "[^1]: first footnote",
    "[^2]: second footnote",
  }

  eq(2, #slides)
  eq({ "Alpha[^1]", "", "[^1]: first footnote" }, slides[1].body)
  eq({ "Beta[^2] and [^1]", "", "[^2]: second footnote", "[^1]: first footnote" }, slides[2].body)
end

T["only actual references pull definitions into a slide"] = function()
  local slides = parse {
    "# First[^1]",
    "```",
    "[^2]",
    "```",
    "[[^2]]",
    "Again[^1]",
    "",
    "[^1]: first",
    "[^2]: second",
  }
  eq({ "```", "[^2]", "```", "[[^2]]", "Again[^1]", "", "[^1]: first" }, slides[1].body)
end

T["should strip final footnote slide"] = function()
  local slides = parse {
    "# First",
    "Alpha[^1]",
    "---",
    "# Footnotes",
    "[^1]: first footnote",
  }

  eq(1, #slides)
  eq("# First", slides[1].title)
  eq({ "Alpha[^1]", "", "[^1]: first footnote" }, slides[1].body)
end

T["ignores separators in code and multiline comments"] = function()
  local slides = parse {
    "# First",
    "```",
    "---",
    "# Not a title",
    "```",
    "%%",
    "---",
    "%%",
    "---",
    "# Second",
  }

  eq(2, #slides)
  eq("# First", slides[1].title)
  eq({ "```", "---", "# Not a title", "```" }, slides[1].body)
  eq("# Second", slides[2].title)
end

return T
