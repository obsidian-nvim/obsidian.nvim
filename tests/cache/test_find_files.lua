local eq = MiniTest.expect.equality
local h = dofile "tests/helpers.lua"

local T, child = h.child_vault {
  post_case = [[
require("obsidian.cache").shutdown()
  ]],
}

T["find files"] = MiniTest.new_set()

T["find files"]["uses the same picker interaction with cache on and off"] = function()
  h.child_mock_vault_contents(child, {
    ["Agenda.md"] = "# Agenda",
    ["Other.md"] = "# Other",
  })

  local result = child.lua [[
local cache = require "obsidian.cache"
local picker = require "obsidian.picker"

local function run(use_cache)
  cache.shutdown()
  if use_cache then
    cache.setup { enabled = true, backend = "memory" }
    assert(vim.wait(1000, function()
      return cache.is_ready()
    end))
  end

  local done = false
  local result
  local mapped
  local selected
  local query_mappings = {
    ["<C-n>"] = { desc = "new", callback = function() end },
  }
  local selection_mappings = {
    ["<C-l>"] = {
      desc = "map",
      callback = function(value)
        mapped = value.filename
      end,
    },
  }
  local original_select = picker.select
  picker.select = function(values, opts, on_choice)
    local entry = vim.iter(values):find(function(value)
      return vim.endswith(value.filename, "Agenda.md")
    end)
    assert(entry)
    local preview = opts.preview_item(entry)
    result = {
      count = #values,
      text = entry.text,
      filename = entry.filename,
      prompt = opts.prompt,
      allow_multiple = opts.allow_multiple,
      query = opts.query,
      query_mappings_forwarded = opts.query_mappings == query_mappings,
      selection_mappings_forwarded = opts.selection_mappings == selection_mappings,
      formatted = opts.format_item(entry),
      preview = vim.api.nvim_buf_get_lines(preview.buf, 0, -1, false),
    }
    vim.api.nvim_buf_delete(preview.buf, { force = true })
    opts.selection_mappings["<C-l>"].callback(entry)
    on_choice { entry }
  end

  picker.find_files {
    dir = Obsidian.dir,
    prompt_title = "Files",
    query = "agenda",
    query_mappings = query_mappings,
    selection_mappings = selection_mappings,
    callback = function(paths)
      selected = paths
      done = true
    end,
  }
  assert(vim.wait(1000, function()
    return done
  end))
  picker.select = original_select

  result.mapped = mapped
  result.selected = selected
  return result
end

return {
  without_cache = run(false),
  with_cache = run(true),
}
  ]]

  for _, key in ipairs {
    "filename",
    "prompt",
    "allow_multiple",
    "query_mappings_forwarded",
    "selection_mappings_forwarded",
    "preview",
    "mapped",
    "selected",
  } do
    eq(result.without_cache[key], result.with_cache[key])
  end

  eq(2, result.without_cache.count)
  eq("Agenda.md", result.without_cache.text)
  eq("agenda", result.without_cache.query)
  eq(1, result.with_cache.count)
  eq("Agenda", result.with_cache.text)
  eq(nil, result.with_cache.query)
  eq("Files", result.with_cache.prompt)
  eq(true, result.with_cache.allow_multiple)
  eq(true, result.with_cache.query_mappings_forwarded)
  eq(true, result.with_cache.selection_mappings_forwarded)
  eq({ "# Agenda" }, result.with_cache.preview)
  eq(true, vim.endswith(result.without_cache.formatted, "Agenda.md"))
  eq(true, vim.endswith(result.with_cache.formatted, "Agenda"))
  eq(result.with_cache.filename, result.with_cache.mapped)
  eq({ result.with_cache.filename }, result.with_cache.selected)
end

T["find files"]["search returns aliases, attachments, and unresolved facts for real backends"] = function()
  h.child_mock_vault_contents(child, {
    ["Note.md"] = table.concat({
      "---",
      "aliases: [Known Alias]",
      "---",
      "[[Known Alias]]",
      "[[Missing]]",
      "A [[Missing|label]]",
      "![[Image.png]]",
      "![[Missing.pdf]]",
    }, "\n"),
    ["Image.png"] = "attachment",
  })

  local result = child.lua [[
local cache = require "obsidian.cache"
local picker = require "obsidian.picker"
local api = require "obsidian.api"
local actions = require "obsidian.actions"
local search = require "obsidian.search"
local fs_util = require "obsidian.util.fs"

Obsidian.opts.note_id_func = function(title)
  return title
end

local function rel(path)
  return fs_util.relpath(tostring(Obsidian.dir), path) or path
end

local function snapshot(backend)
  cache.shutdown()
  cache.setup { enabled = true, backend = backend }

  local interactions = 0
  local original_select = picker.select
  local original_confirm = api.confirm
  local original_open = vim.ui.open
  local original_add_attachment = actions.add_attachment
  picker.select = function()
    interactions = interactions + 1
  end
  api.confirm = function()
    interactions = interactions + 1
  end
  vim.ui.open = function()
    interactions = interactions + 1
  end
  actions.add_attachment = function()
    interactions = interactions + 1
  end

  local candidates
  search.find_files({
    dir = Obsidian.dir,
    show_existing_only = false,
    show_attachments = true,
  }, function(values)
    candidates = values
  end)
  assert(vim.wait(1000, function()
    return candidates ~= nil
  end))

  local alias_query
  search.find_files({ dir = Obsidian.dir, query = "known alias" }, function(values)
    alias_query = values
  end)

  picker.select = original_select
  api.confirm = original_confirm
  vim.ui.open = original_open
  actions.add_attachment = original_add_attachment

  local facts = vim.tbl_map(function(entry)
    local data = entry.user_data
    local raws = vim.tbl_map(function(reference)
      return reference.raw
    end, data.references or {})
    table.sort(raws)
    return {
      text = entry.text,
      path = rel(entry.filename),
      attachment = data.attachment,
      missing = data.missing,
      target = data.target,
      reference_count = #raws,
      reference_raw = raws,
    }
  end, candidates)
  table.sort(facts, function(a, b)
    return a.text < b.text
  end)

  local aliases = vim.tbl_map(function(entry)
    return entry.user_data.alias
  end, alias_query)
  table.sort(aliases)

  cache.shutdown()
  return {
    interactions = interactions,
    facts = facts,
    aliases = aliases,
  }
end

return {
  memory = snapshot "memory",
  json = snapshot "json",
}
  ]]

  eq(result.memory, result.json)
  eq(0, result.memory.interactions)
  eq({ "Known Alias" }, result.memory.aliases)
  eq({
    {
      text = "Image.png",
      path = "Image.png",
      attachment = true,
      missing = false,
      reference_count = 0,
      reference_raw = {},
    },
    {
      text = "Missing",
      path = "Missing.md",
      attachment = false,
      missing = true,
      target = "Missing",
      reference_count = 2,
      reference_raw = { "[[Missing]]", "[[Missing|label]]" },
    },
    {
      text = "Missing.pdf",
      path = "attachments/Missing.pdf",
      attachment = true,
      missing = true,
      target = "Missing.pdf",
      reference_count = 1,
      reference_raw = { "![[Missing.pdf]]" },
    },
    {
      text = "Note",
      path = "Note.md",
      attachment = false,
      missing = false,
      reference_count = 0,
      reference_raw = {},
    },
    {
      text = "Note | Known Alias",
      path = "Note.md",
      attachment = false,
      missing = false,
      reference_count = 0,
      reference_raw = {},
    },
  }, result.memory.facts)
end

T["find files"]["search uses path enumeration for all-file and outside-vault requests"] = function()
  h.child_mock_vault_contents(child, {
    ["Note.md"] = "---\naliases: [Known Alias]\n---\n[[Missing]]",
    ["plain.txt"] = "text",
  })
  h.child_setup_cache(child)

  local function list(dir, all_files)
    local result = h.child_await(
      child,
      ([=[
      require("obsidian.search").find_files({
        dir = %q, include_non_markdown = %s, show_existing_only = false,
      }, function(entries, filtered)
        done { entries = entries, filtered = filtered }
      end)
    ]=]):format(tostring(dir), tostring(all_files))
    )
    local names = vim.tbl_map(function(entry)
      return entry.text
    end, result.entries)
    table.sort(names)
    eq(false, result.filtered)
    return names
  end

  eq({ "Note.md", "plain.txt" }, list(child.Obsidian.dir, true))
  local outside = child.lua [[
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir)
    vim.fn.writefile({"# Elsewhere"}, dir .. "/Elsewhere.md")
    return dir
  ]]
  eq({ "Elsewhere.md" }, list(outside, false))
  child.lua("vim.fn.delete(..., 'rf')", { outside })
end

T["find files"]["picker previews and creates unresolved notes"] = function()
  h.child_mock_vault_contents(child, {
    ["Note.md"] = "[[Missing]]\nA [[Missing|label]]",
  })
  h.child_setup_cache(child)

  local result = child.lua [[
local api = require "obsidian.api"
local picker = require "obsidian.picker"
local picker_util = require "obsidian.picker.util"

local original_select = picker.select
local original_confirm = api.confirm
local original_create = api.create_new_note
local original_open = api.open_note
local result = { confirm_calls = 0, create_calls = 0 }

Obsidian.opts.note_id_func = function(title)
  return title
end

picker.select = function(values, opts, on_choice)
  local missing = vim.iter(values):find(function(entry)
    return entry.text == "Missing"
  end)
  local preview = opts.preview_item(missing)
  result.preview = vim.api.nvim_buf_get_lines(preview.buf, 0, -1, false)
  result.preview_filetype = vim.bo[preview.buf].filetype
  result.formatted = opts.format_item(missing)
  result.expected_formatted = picker_util.make_display(missing)
  result.reference_count = #missing.user_data.references
  vim.api.nvim_buf_delete(preview.buf, { force = true })
  on_choice { missing }
end
api.confirm = function()
  result.confirm_calls = result.confirm_calls + 1
  return "Create New Note"
end
api.create_new_note = function(location, callback, opts)
  result.create_calls = result.create_calls + 1
  result.location = location
  result.references = opts.references
  result.source_path = opts.source_path
  callback { { uri = vim.uri_from_fname(tostring(Obsidian.dir / "Missing.md")) } }
end
api.open_note = function(path)
  result.opened = path
end

picker.find_files {
  dir = Obsidian.dir,
  show_existing_only = false,
}

picker.select = original_select
api.confirm = original_confirm
api.create_new_note = original_create
api.open_note = original_open
return result
  ]]

  eq(1, result.confirm_calls)
  eq(1, result.create_calls)
  eq("Missing", result.location)
  eq(2, result.reference_count)
  eq(2, #result.references)
  eq(true, vim.endswith(result.source_path, "Note.md"))
  eq(true, vim.endswith(result.opened, "Missing.md"))
  eq(result.expected_formatted, result.formatted)
  eq("markdown", result.preview_filetype)
  eq({
    "Note.md:1:1",
    "",
    "```markdown",
    "[[Missing]]",
    "```",
    "",
    "Note.md:2:3",
    "",
    "```markdown",
    "[[Missing|label]]",
    "```",
  }, result.preview)
end

T["find files"]["picker owns existing and missing attachment actions"] = function()
  h.child_mock_vault_contents(child, {
    ["Note.md"] = "![[Image.png]]\n![[Missing.pdf]]",
    ["Image.png"] = "attachment",
  })
  h.child_setup_cache(child)

  local result = child.lua [[
local actions = require "obsidian.actions"
local picker = require "obsidian.picker"

local original_select = picker.select
local original_open = vim.ui.open
local original_add_attachment = actions.add_attachment
local result = {}
picker.state.calling_bufnr = 42

picker.select = function(values, _, on_choice)
  local selected = {}
  for _, entry in ipairs(values) do
    if entry.text == "Image.png" or entry.text == "Missing.pdf" then
      selected[#selected + 1] = entry
    end
  end
  on_choice(selected)
end
vim.ui.open = function(path)
  result.opened = path
end
actions.add_attachment = function(src, opts)
  result.added = { src = src, opts = opts }
end

picker.find_files {
  dir = Obsidian.dir,
  show_existing_only = false,
  show_attachments = true,
}

picker.select = original_select
vim.ui.open = original_open
actions.add_attachment = original_add_attachment
return result
  ]]

  eq(true, vim.endswith(result.opened, "Image.png"))
  eq(nil, result.added.src)
  eq(false, result.added.opts.insert)
  eq(42, result.added.opts.bufnr)
  eq(true, vim.endswith(result.added.opts.dst, "Missing.pdf"))
end

T["find files"]["custom callbacks bypass picker open and create policy"] = function()
  h.child_mock_vault_contents(child, {
    ["Note.md"] = "[[Missing]]\n![[Image.png]]\n![[Missing.pdf]]",
    ["Image.png"] = "attachment",
  })
  h.child_setup_cache(child)

  local result = child.lua [[
local actions = require "obsidian.actions"
local api = require "obsidian.api"
local picker = require "obsidian.picker"
local picker_util = require "obsidian.picker.util"

local original_select = picker.select
local original_confirm = api.confirm
local original_open = vim.ui.open
local original_add_attachment = actions.add_attachment
local original_open_notes = picker_util.open_notes
local result = { policy_calls = 0 }

Obsidian.opts.note_id_func = function(title)
  return title
end

picker.select = function(values, _, on_choice)
  local selected = {}
  for _, entry in ipairs(values) do
    if entry.text == "Missing" or entry.text == "Image.png" or entry.text == "Missing.pdf" then
      selected[#selected + 1] = entry
    end
  end
  on_choice(selected)
end
api.confirm = function()
  result.policy_calls = result.policy_calls + 1
end
vim.ui.open = function()
  result.policy_calls = result.policy_calls + 1
end
actions.add_attachment = function()
  result.policy_calls = result.policy_calls + 1
end
picker_util.open_notes = function()
  result.policy_calls = result.policy_calls + 1
end

picker.find_files {
  dir = Obsidian.dir,
  show_existing_only = false,
  show_attachments = true,
  callback = function(paths)
    result.paths = vim.tbl_map(function(path)
      return vim.fs.basename(path)
    end, paths)
    table.sort(result.paths)
  end,
}

picker.select = original_select
api.confirm = original_confirm
vim.ui.open = original_open
actions.add_attachment = original_add_attachment
picker_util.open_notes = original_open_notes
return result
  ]]

  eq(0, result.policy_calls)
  eq({ "Image.png", "Missing.md", "Missing.pdf" }, result.paths)
end

T["find files"]["cancellation does not invoke callbacks or picker policy"] = function()
  h.child_mock_vault_contents(child, {
    ["Note.md"] = "[[Missing]]",
  })
  h.child_setup_cache(child)

  local result = child.lua [[
local api = require "obsidian.api"
local picker = require "obsidian.picker"
local picker_util = require "obsidian.picker.util"

local original_select = picker.select
local original_confirm = api.confirm
local original_open_notes = picker_util.open_notes
local result = { callback_calls = 0, policy_calls = 0 }

picker.select = function(_, _, on_choice)
  on_choice {}
end
api.confirm = function()
  result.policy_calls = result.policy_calls + 1
end
picker_util.open_notes = function()
  result.policy_calls = result.policy_calls + 1
end

picker.find_files {
  dir = Obsidian.dir,
  show_existing_only = false,
  callback = function()
    result.callback_calls = result.callback_calls + 1
  end,
}

picker.select = original_select
api.confirm = original_confirm
picker_util.open_notes = original_open_notes
return result
  ]]

  eq(0, result.callback_calls)
  eq(0, result.policy_calls)
end

return T
