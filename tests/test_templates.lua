local T = dofile("tests/helpers.lua").temp_vault
local new_set, eq = MiniTest.new_set, MiniTest.expect.equality
local M = require "obsidian.templates"
local moment = require "obsidian.lib.moment"
local Note = require "obsidian.note"
local api = require "obsidian.api"
local editor_prompt = require "obsidian.editor.prompt"
require "obsidian.client"

---Get a template context from a client.
---
---@param ctx? obsidian.TemplateContext|{}
---
---@return obsidian.TemplateContext ctx
local tmp_template_context = function(ctx)
  return vim.tbl_extend("keep", ctx or {}, {
    type = "insert_template",
    templates_dir = api.templates_dir(),
    partial_note = Note.new("FOO", { "FOO" }, {}),
  })
end

T["substitute_template_variables()"] = new_set()

T["substitute_template_variables()"]["should replace multiple unknown variables using their original positions"] = function()
  local original_input = editor_prompt.input
  local prompts = {}
  editor_prompt.input = function(prompt)
    prompts[#prompts + 1] = prompt
    return ({ first = "Alice", second = "Bob" })[prompt:match "'([^']+)' "]
  end
  local ok, result = pcall(M.substitute_template_variables, "{{first}} and {{second}}", tmp_template_context())
  editor_prompt.input = original_input
  if not ok then
    error(result)
  end
  eq("Alice and Bob", result)
  eq(2, #prompts)
end

T["substitute_template_variables()"]["should not reprocess replacement values"] = function()
  local original_input = editor_prompt.input
  local prompts = 0
  editor_prompt.input = function()
    prompts = prompts + 1
    return "100% {{literal}}"
  end
  local ok, result = pcall(M.substitute_template_variables, "{{unknown}} {{title}}", tmp_template_context())
  editor_prompt.input = original_input
  if not ok then
    error(result)
  end
  eq("100% {{literal}} FOO", result)
  eq(1, prompts)
end

T["substitute_template_variables()"]["should preserve skipped variables next to replacements"] = function()
  local original_input = editor_prompt.input
  editor_prompt.input = function(prompt)
    return prompt:find("second", 1, true) and "Bob" or nil
  end
  local ok, result = pcall(M.substitute_template_variables, "{{first}} {{second}}", tmp_template_context())
  editor_prompt.input = original_input
  if not ok then
    error(result)
  end
  eq("{{first}} Bob", result)
end

T["substitute_template_variables()"]["should allow escaped literal braces without prompting"] = function()
  local original_input = editor_prompt.input
  editor_prompt.input = function()
    error "escaped braces must not prompt"
  end
  local ok, result =
    pcall(M.substitute_template_variables, [[\{{date\}} \{{unknown\}} \{{ \}} {{}}]], tmp_template_context())
  editor_prompt.input = original_input
  if not ok then
    error(result)
  end
  eq("{{date}} {{unknown}} {{ }} {{}}", result)
end

T["substitute_template_variables()"]["should substitute built-in variables"] = function()
  local text = "today is {{date}} and the title of the note is {{title}}"
  eq(
    string.format("today is %s and the title of the note is %s", os.date "%Y-%m-%d", "FOO"),
    M.substitute_template_variables(text, tmp_template_context())
  )
end

T["substitute_template_variables()"]["should support moment date_format"] = function()
  local previous = Obsidian.opts.templates.date_format
  Obsidian.opts.templates.date_format = "YYYY-MM-DD"

  local text = "today is {{date}}"
  eq(
    string.format("today is %s", moment.format(os.time(), "YYYY-MM-DD")),
    M.substitute_template_variables(text, tmp_template_context())
  )

  Obsidian.opts.templates.date_format = previous
end

T["substitute_template_variables()"]["should support template suffix"] = function()
  local text = "year is {{date:YYYY}} and hour is {{time:HH}}"
  eq(
    string.format("year is %s and hour is %s", moment.format(os.time(), "YYYY"), moment.format(os.time(), "HH")),
    M.substitute_template_variables(text, tmp_template_context())
  )
end

T["substitute_template_variables()"]["should substitute custom variables"] = function()
  Obsidian.opts.templates.substitutions = {
    weekday = function()
      return "Monday"
    end,
  }
  local text = "today is {{weekday}}"
  eq("today is Monday", M.substitute_template_variables(text, tmp_template_context()))

  eq(1, vim.tbl_count(Obsidian.opts.templates.substitutions))
  eq("function", type(Obsidian.opts.templates.substitutions.weekday))
end

T["substitute_template_variables()"]["should substitute consecutive custom variables"] = function()
  Obsidian.opts.templates.substitutions = {
    value = function()
      return "VALUE"
    end,
  }
  local text = "{{value}} and then {{value}} and then {{value}}"
  eq("VALUE and then VALUE and then VALUE", M.substitute_template_variables(text, tmp_template_context()))
end

T["substitute_template_variables()"]["should substitute string values"] = function()
  Obsidian.opts.templates.substitutions = {
    username = "obsidian-nvim",
  }
  local text = "author: {{username}}"
  eq("author: obsidian-nvim", M.substitute_template_variables(text, tmp_template_context()))
end

T["substitute_template_variables()"]["should provide substitution functions with template context"] = function()
  Obsidian.opts.templates.substitutions = {
    test_var = function(ctx)
      return tostring(ctx.template_name)
    end,
  }
  local text = "my template is: {{test_var}}"
  local ctx = tmp_template_context { template_name = "My Template.md" }
  eq("my template is: My Template.md", M.substitute_template_variables(text, ctx))
end

T["substitute_template_variables()"]["should pass suffix to substitution functions"] = function()
  Obsidian.opts.templates.substitutions = {
    test_var = function(_, suffix)
      return string.format("%s", suffix)
    end,
  }
  local text = "value is {{test_var:hello}}"
  eq("value is hello", M.substitute_template_variables(text, tmp_template_context()))
end

T["templates_dir()"] = new_set()

T["templates_dir()"]["should support an absolute path outside the vault"] = function()
  local Path = require "obsidian.path"
  local Workspace = require "obsidian.workspace"
  local templates_dir = Path.temp { suffix = "-templates" }
  templates_dir:mkdir()

  local malformed_dir = Obsidian.dir / templates_dir
  local ws = assert(Workspace.new {
    path = Obsidian.dir,
    overrides = { templates = { folder = tostring(templates_dir) } },
  })
  Workspace.set(ws)

  eq(templates_dir, api.templates_dir())
  eq(false, malformed_dir:exists())

  vim.fn.delete(tostring(templates_dir), "rf")
end

T["clone_template()"] = new_set()

T["clone_template()"]["should transfer title from partial_note"] = function()
  vim.fn.writefile({}, tostring(Obsidian.dir / "templates" / "basic.md"))

  local destination = Obsidian.dir / "test-note.md"
  local partial = Note.new("1234-ABCD", {}, {}, nil, "My Note Title")

  local result = M.clone_template {
    type = "clone_template",
    template_name = "basic.md",
    destination_path = destination,
    templates_dir = api.templates_dir(),
    partial_note = partial,
  }

  eq("My Note Title", result.title)
end

T["clone_template()"]["substitutes variables without changing line endings"] = function()
  local template = Obsidian.dir / "templates" / "crlf.md"
  require("obsidian.fs").write_file(tostring(template), "{{title}}\r\n\r\nlast line")

  local destination = Obsidian.dir / "test-note.md"
  M.clone_template {
    type = "clone_template",
    template_name = "crlf.md",
    destination_path = destination,
    templates_dir = api.templates_dir(),
    partial_note = Note.new("test-note", {}, {}, nil, "My Note Title"),
  }

  local file = assert(io.open(tostring(destination), "rb"))
  local contents = file:read "*a"
  file:close()
  eq("My Note Title\r\n\r\nlast line", contents)
end

T["config.normalize()"] = new_set()

T["config.normalize()"]["custom substitutions should not clobber defaults"] = function()
  local config = require "obsidian.config"
  local opts = config.normalize {
    workspaces = { { path = tostring(Obsidian.dir) } },
    templates = {
      substitutions = {
        weekday = function()
          return "Monday"
        end,
      },
    },
  }

  -- User's custom substitution should be present.
  eq("function", type(opts.templates.substitutions.weekday))

  -- Default substitutions should also be present.
  eq("function", type(opts.templates.substitutions.date))
  eq("function", type(opts.templates.substitutions.time))
  eq("function", type(opts.templates.substitutions.title))
  eq("function", type(opts.templates.substitutions.id))
  eq("function", type(opts.templates.substitutions.path))
end

T["config.normalize()"]["custom ui checkboxes should not clobber defaults"] = function()
  local config = require "obsidian.config"
  local opts = config.normalize {
    workspaces = { { path = tostring(Obsidian.dir) } },
    ui = {
      checkboxes = {
        ["?"] = { char = "", hl_group = "ObsidianQuestion" },
      },
    },

    legacy_commands = false,
  }

  -- User's custom checkbox should be present.
  eq("", opts.ui.checkboxes["?"].char)

  -- Default checkboxes should also be present.
  eq("obsidiantodo", opts.ui.checkboxes[" "].hl_group)
  eq("obsidiandone", opts.ui.checkboxes["x"].hl_group)
  eq("obsidiantilde", opts.ui.checkboxes["~"].hl_group)
end

T["config.normalize()"]["list_fields should append rather than replace"] = function()
  local config = require "obsidian.config"
  local opts = config.normalize {
    workspaces = { { path = tostring(Obsidian.dir) } },
    open = {
      schemes = { "obsidian" },
    },
    legacy_commands = false,
  }

  -- User's custom scheme should be present.
  eq(true, vim.tbl_contains(opts.open.schemes, "obsidian"))

  -- Default schemes should also be present (appended, not replaced).
  eq(true, vim.tbl_contains(opts.open.schemes, "https"))
  eq(true, vim.tbl_contains(opts.open.schemes, "http"))
  eq(true, vim.tbl_contains(opts.open.schemes, "file"))
  eq(true, vim.tbl_contains(opts.open.schemes, "mailto"))
end

T["config.normalize()"]["vim.NIL should remove a default value"] = function()
  local config = require "obsidian.config"
  local opts = config.normalize {
    workspaces = { { path = tostring(Obsidian.dir) } },
    new_notes_location = vim.NIL,
  }

  -- The field should be nil, not the default "current_dir".
  eq(nil, opts.new_notes_location)
end

return T
