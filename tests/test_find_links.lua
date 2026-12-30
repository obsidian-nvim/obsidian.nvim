local h = dofile "tests/helpers.lua"
local T, child = h.child_vault()
local eq = MiniTest.expect.equality

local function setup(files, current)
  h.child_mock_vault_contents(child, files)
  child.cmd("edit " .. vim.fn.fnameescape(tostring(child.Obsidian.dir / current)))
  h.child_setup_cache(child)
end

local function outgoing(source, target)
  setup({ ["source.md"] = source, [target .. ".md"] = "# " .. target }, "source.md")
  return child.lua [[
    local note = require("obsidian.note").get(0)
    local suggestions = require("obsidian.note.link_suggestion").find(note)
    return vim.tbl_map(function(s) return s.text end, suggestions)
  ]]
end

local function incoming(alpha, beta)
  setup({ ["alpha.md"] = alpha, ["beta.md"] = beta }, "alpha.md")
  return h.child_await(
    child,
    [[
      local note = require("obsidian.note").get(0)
      require("obsidian.search").find_backlinks_suggestions_async(note, {}, function(matches)
        done(vim.tbl_map(function(m) return m.suggestion.text end, matches))
      end)
    ]],
    { desc = "incoming link suggestions" }
  )
end

T["find_outgoing"] = MiniTest.new_set()

T["find_outgoing"]["finds plain-text mention of another note"] = function()
  eq({ "target" }, outgoing("# Source\n\nI refer to target in plain text.", "target"))
end

T["find_outgoing"]["applies selected target without reopening target picker"] = function()
  setup({
    ["target.md"] = "# Target",
    ["nested/target.md"] = "# Target",
    ["source.md"] = "# Source\n\nTarget appears here.",
  }, "source.md")

  local result = child.lua [[
    local prompts = {}
    require("obsidian.picker").select = function(items, opts, callback)
      prompts[#prompts + 1] = opts.prompt
      callback { items[1] }
    end
    require("obsidian.actions").link_suggestions()
    assert(vim.wait(1000, function() return #prompts >= 2 end))
    return { prompts = prompts, lines = vim.api.nvim_buf_get_lines(0, 0, -1, false) }
  ]]

  eq({ "Outgoing link targets", "Outgoing locations" }, result.prompts)
  local content = table.concat(result.lines, "\n")
  assert(content:find("[[", 1, true), "selected mention should be converted to a link: " .. content)
  assert(content:find("target", 1, true), "link should reference selected target")
end

T["find_outgoing"]["applies multiple locations from right to left"] = function()
  setup({ ["target.md"] = "# Target", ["source.md"] = "# Source\n\nTarget, then Target." }, "source.md")
  local content = child.lua [[
    local calls = 0
    require("obsidian.picker").select = function(items, _, callback)
      calls = calls + 1
      callback(calls == 1 and { items[1] } or items)
    end
    require("obsidian.actions").link_suggestions()
    assert(vim.wait(1000, function() return calls >= 2 end))
    return vim.api.nvim_buf_get_lines(0, 2, 3, false)[1]
  ]]

  eq(true, content:match "^%[%[.-%]%], then %[%[.-%]%]%.$" ~= nil, content)
end

T["find_outgoing"]["skips already-linked text"] = function()
  eq({ "Target" }, outgoing("Already linked: [[target]] and also Target in plain.", "target"))
end

T["find_outgoing"]["skips text inside fenced code block"] = function()
  eq({ "Go" }, outgoing("```\nGo is mentioned here\n```\n\nGo outside the fence.", "Go"))
end

T["find_outgoing"]["skips inline code spans"] = function()
  eq({ "MyNote" }, outgoing("Use `MyNote` in code and MyNote outside.", "mynote"))
end

T["find_incoming"] = MiniTest.new_set()

T["find_incoming"]["scans other notes for plain-text mentions"] = function()
  eq({ "Alpha" }, incoming("# Alpha", "# Beta\n\nAlpha is referenced here."))
end

T["find_incoming"]["matches aliases of current note"] = function()
  eq({ "Al" }, incoming('---\naliases: ["Al"]\n---\n# Alpha', "# Beta\n\nAl is a short name."))
end

T["find_incoming"]["filters same-name symbols to the current note path"] = function()
  setup({ ["alpha.md"] = "# Alpha", ["history/alpha.md"] = "# Alpha" }, "alpha.md")
  local symbols = child.lua [[
    return require("obsidian.note.link_suggestion").symbols_for_path(vim.api.nvim_buf_get_name(0))
  ]]

  eq(1, #symbols)
  eq("alpha", symbols[1].text_lower)
  eq({ tostring(child.Obsidian.dir / "alpha.md") }, symbols[1].target_paths)
end

T["find_incoming"]["applies multiple locations in one file from right to left"] = function()
  setup({ ["alpha.md"] = "# Alpha", ["beta.md"] = "# Beta\n\nAlpha, then Alpha." }, "alpha.md")
  local has_mappings = child.lua [[
    Obsidian.opts.frontmatter.enabled = false
    local picker_opts
    require("obsidian.picker").select = function(items, opts, callback)
      picker_opts = opts
      callback(items)
    end
    require("obsidian.actions").backlink_suggestions()
    assert(vim.wait(1000, function() return picker_opts ~= nil end))
    return picker_opts.selection_mappings ~= nil
  ]]

  eq(false, has_mappings)
  local content = h.read(child.Obsidian.dir / "beta.md")[3]
  eq(true, content:match "^%[%[.-%]%], then %[%[.-%]%]%.$" ~= nil, content)
end

T["find_incoming"]["does not match text inside existing wikilinks"] = function()
  eq({ "Alpha" }, incoming("# Alpha", "# Beta\n\n[[Alpha]] and raw Alpha text."))
end

return T
