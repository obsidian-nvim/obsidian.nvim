local eq = MiniTest.expect.equality

local h = dofile "tests/helpers.lua"

local T, child = h.child_vault()

T["quick switch"] = MiniTest.new_set()

T["quick switch"]["passes config to find notes"] = function()
  local captured = child.lua [[
local captured
local original = Obsidian.picker.find_notes
Obsidian.opts.quick_switch.show_existing_only = false
Obsidian.opts.quick_switch.show_attachments = true
Obsidian.picker.find_notes = function(opts)
  captured = opts
end
require "obsidian.commands.quick_switch" { args = "foo" }
Obsidian.picker.find_notes = original
return captured
  ]]

  eq("Quick Switch", captured.prompt_title)
  eq("foo", captured.query)
  eq(false, captured.show_existing_only)
  eq(true, captured.show_attachments)
end

T["quick switch"]["find notes passes options to find files"] = function()
  local captured = child.lua [[
local picker = require "obsidian.picker"
local captured
local original = picker.find_files
picker.find_files = function(opts)
  captured = opts
end
picker.find_notes {
  no_default_mappings = true,
  show_existing_only = false,
  show_attachments = true,
}
picker.find_files = original
return captured
  ]]

  eq(false, captured.show_existing_only)
  eq(true, captured.show_attachments)
end

T["quick switch"]["cache picker filters attachments and missing links"] = function()
  h.child_mock_vault_contents(child, {
    ["Note.md"] = "---\naliases: [Known Alias]\n---\n# Note\n[[Known Alias]]\n[[Missing]]\n![[Image.png]]\n![[Missing.pdf]]\nA [[Missing|label]]",
    ["Image.png"] = "attachment",
  })
  h.child_setup_cache(child)

  local result = child.lua [[
local picker = require "obsidian.picker"
local picker_util = require "obsidian.picker.util"
local cache = require "obsidian.cache"
local icons = require "obsidian.icons"
local original_select = picker.select
local snapshots = {}
local pick_opts
local selected_entries
local on_choice

local function seen(values)
  local out = {}
  for _, entry in ipairs(values) do
    out[entry.text] = true
  end
  return out
end

local function user_data_by_text(values)
  local out = {}
  for _, entry in ipairs(values) do
    out[entry.text] = entry.user_data
  end
  return out
end

picker.select = function(values, opts, callback)
  pick_opts = opts
  on_choice = callback
  if #snapshots < 2 then
    snapshots[#snapshots + 1] = seen(values)
  else
    snapshots[#snapshots + 1] = user_data_by_text(values)
    selected_entries = values
  end
end

local attachments_all = cache.attachments.all
local attachment_reads = 0
cache.attachments.all = function()
  attachment_reads = attachment_reads + 1
  return attachments_all()
end
picker.find_files {}
cache.attachments.all = attachments_all
picker.find_files { show_existing_only = false }
picker.find_files { show_existing_only = false, show_attachments = true }

local formatted_missing = picker_util.make_display {
  text = "Missing",
  user_data = { missing = true },
}
local formatted_image = picker_util.make_display {
  text = "Image.png",
  filename = "Image.png",
  user_data = { attachment = true },
}

local function find_entry(text)
  for _, entry in ipairs(selected_entries) do
    if entry.text == text then
      return entry
    end
  end
end

local missing_preview = pick_opts.preview_item(find_entry "Missing")
local existing_preview = pick_opts.preview_item(find_entry "Note")
local missing_preview_lines = vim.api.nvim_buf_get_lines(missing_preview.buf, 0, -1, false)
local existing_preview_lines = vim.api.nvim_buf_get_lines(existing_preview.buf, 0, -1, false)

local actions = require "obsidian.actions"
local attachment = require "obsidian.attachment"
local original_add_attachment = actions.add_attachment
local captured_add_attachment
local expected_missing_attachment_path = attachment.resolve_attachment_path(
  "Missing.pdf",
  vim.fs.joinpath(tostring(Obsidian.dir), "Note.md")
)
actions.add_attachment = function(src, opts)
  captured_add_attachment = { src = src, opts = opts }
end
on_choice {
  {
  text = "Missing.pdf",
  filename = expected_missing_attachment_path,
  user_data = { attachment = true, missing = true },
  },
}
actions.add_attachment = original_add_attachment
picker.select = original_select

return {
  default_seen = snapshots[1],
  attachment_reads = attachment_reads,
  missing_seen = snapshots[2],
  attachment_seen = snapshots[3],
  formatted_missing = formatted_missing,
  formatted_image = formatted_image,
  expected_missing = icons.get_icon { user_data = { missing = true } } .. " Missing",
  expected_image = icons.get_icon { filename = "Image.png" } .. " Image.png",
  captured_add_attachment = captured_add_attachment,
  expected_missing_attachment_path = expected_missing_attachment_path,
  missing_preview_lines = missing_preview_lines,
  missing_preview_filetype = vim.bo[missing_preview.buf].filetype,
  missing_preview_bufhidden = vim.bo[missing_preview.buf].bufhidden,
  existing_preview_lines = existing_preview_lines,
  existing_preview_filetype = vim.bo[existing_preview.buf].filetype,
}
  ]]

  eq(0, result.attachment_reads)
  eq(true, result.default_seen["Note"])
  eq(true, result.default_seen["Note | Known Alias"])
  eq(nil, result.default_seen["Image.png"])
  eq(nil, result.default_seen["Missing"])
  eq(nil, result.default_seen["Missing.pdf"])

  eq(true, result.missing_seen["Note"])
  eq(nil, result.missing_seen["Known Alias"])
  eq(true, result.missing_seen["Missing"])
  eq(nil, result.missing_seen["Image.png"])
  eq(nil, result.missing_seen["Missing.pdf"])

  eq({ attachment = false, missing = false }, result.attachment_seen["Note"])
  eq(false, result.attachment_seen["Missing"].attachment)
  eq(true, result.attachment_seen["Missing"].missing)
  eq(2, #result.attachment_seen["Missing"].references)
  eq({ attachment = true, missing = false }, result.attachment_seen["Image.png"])
  eq(true, result.attachment_seen["Missing.pdf"].attachment)
  eq(true, result.attachment_seen["Missing.pdf"].missing)
  eq(result.expected_missing, result.formatted_missing)
  eq(result.expected_image, result.formatted_image)
  eq(nil, result.captured_add_attachment.src)
  eq(false, result.captured_add_attachment.opts.insert)
  eq(result.expected_missing_attachment_path, result.captured_add_attachment.opts.dst)
  eq({
    "Note.md:6:1",
    "",
    "```markdown",
    "[[Missing]]",
    "```",
    "",
    "Note.md:9:3",
    "",
    "```markdown",
    "[[Missing|label]]",
    "```",
  }, result.missing_preview_lines)
  eq("markdown", result.missing_preview_filetype)
  eq("wipe", result.missing_preview_bufhidden)
  eq({
    "---",
    "aliases: [Known Alias]",
    "---",
    "# Note",
    "[[Known Alias]]",
    "[[Missing]]",
    "![[Image.png]]",
    "![[Missing.pdf]]",
    "A [[Missing|label]]",
  }, result.existing_preview_lines)
  eq("markdown", result.existing_preview_filetype)
end

T["quick switch"]["reuses predictions without caching the query or selection callback"] = function()
  h.child_mock_vault_contents(child, { ["Source.md"] = "[[Missing]]", ["Other.md"] = "# Other" })
  h.child_setup_cache(child)
  local result = child.lua [[
    local calls, choices = 0, {}
    Obsidian.opts.note_id_func = function(title)
      calls = calls + 1
      return title
    end
    local picker = require "obsidian.picker"
    picker.select = function(items, _, choose)
      assert(#items == 1)
      choose(items)
    end
    local function open(query)
      picker.find_notes {
        query = query,
        show_existing_only = false,
        callback = function(paths) choices[query] = vim.fs.basename(paths[1]) end,
      }
    end
    open("missing")
    open("other")
    require("obsidian.cache").notes.update(tostring(Obsidian.dir / "Other.md"), { aliases = { "New" } })
    open("MISSING")
    Obsidian.opts.note_id_func = function(title) return "new-" .. title end
    open("Missing")
    return { calls, choices }
  ]]
  eq({ 1, { missing = "Missing.md", other = "Other.md", MISSING = "Missing.md", Missing = "new-Missing.md" } }, result)
end

T["quick switch"]["existing attachments work without parsing notes or enabling the cache"] = function()
  h.child_mock_vault_contents(child, { ["Note.md"] = "[[Missing]]", ["photo.jpg"] = "", ["skip.txt"] = "" })
  h.child_setup_cache(child, { enabled = false })
  local result = h.child_await(
    child,
    [[
    local picker = require "obsidian.picker"
    picker.select = function(entries)
      local labels = {}
      for _, entry in ipairs(entries) do labels[entry.text] = entry.user_data.attachment end
      done(labels)
    end
    picker.find_notes { show_existing_only = true, show_attachments = true }
  ]]
  )
  eq({ Note = false, ["photo.jpg"] = true }, result)
end

T["quick switch"]["resolves explicit relative links from their source note"] = function()
  h.child_mock_vault_contents(child, {
    ["Existing.md"] = "# Existing",
    ["Root.md"] = "# Root",
    ["nested/Source.md"] = "[[./Existing]]\n[[../Root]]",
  })
  child.lua [[
Obsidian.opts.note_id_func = function(title)
  return title
end
  ]]
  h.child_setup_cache(child)

  local missing = child.lua [[
local picker = require "obsidian.picker"
local original_select = picker.select
local targets = {}
picker.select = function(values)
  for _, entry in ipairs(values) do
    if entry.user_data and entry.user_data.missing then
      targets[#targets + 1] = entry.user_data.target
    end
  end
end
picker.find_files { show_existing_only = false }
picker.select = original_select
return targets
  ]]

  eq({ "./Existing" }, missing)
end

T["quick switch"]["ignores missing links without a note filename"] = function()
  h.child_mock_vault_contents(child, {
    ["Note.md"] = "[[nix/]]",
  })

  child.lua [[
Obsidian.opts.note_id_func = function(title)
  assert(title ~= nil, "note_id_func requires a title")
  return title
end
  ]]
  h.child_setup_cache(child)

  local result = child.lua [[
local picker = require "obsidian.picker"
local original_select = picker.select
local entries

picker.select = function(values)
  entries = values
end
picker.find_files { show_existing_only = false }
picker.select = original_select

return vim.tbl_map(function(entry)
  return entry.text
end, entries)
  ]]

  eq({ "Note" }, result)
end

T["quick switch"]["creating a missing note updates its cached references across directories"] = function()
  h.child_mock_vault_contents(child, {
    ["Note.md"] = "[[Missing]]\nA [[Missing|label]]\n![[PHOTO.PNG]]\n![[Missing#Parent#Child|alias]]\n[block](Missing#^id)",
    ["sub/Other.md"] = "[[Missing]]",
  })

  child.lua [[
Obsidian.opts.note_id_func = function(title)
  return "generated-" .. title
end
  ]]
  h.child_setup_cache(child)

  local result = child.lua [[
local api = require "obsidian.api"
local picker = require "obsidian.picker"
local create_calls = 0
local enumeration_create_calls
local predicted_path
local uppercase_attachment

Obsidian.opts.callbacks.create_note = function()
  create_calls = create_calls + 1
end

local original_select = picker.select
local original_confirm = api.confirm
local original_open_note = api.open_note
picker.select = function(values, _, callback)
  local missing
  for _, entry in ipairs(values) do
    if entry.text == "Missing" then
      missing = entry
      predicted_path = entry.filename
    elseif entry.text == "PHOTO.PNG" then
      uppercase_attachment = entry
    end
  end
  enumeration_create_calls = create_calls
  callback { missing }
end
api.confirm = function(prompt)
  if prompt == "How to handle missing reference?" then
    return "Create New Note"
  end
  return "Yes"
end
api.open_note = function() end

picker.find_files {
  show_existing_only = false,
  show_attachments = true,
}

picker.select = original_select
api.confirm = original_confirm
api.open_note = original_open_note

local note_path = tostring(Obsidian.dir / "generated-Missing.md")
return {
  enumeration_create_calls = enumeration_create_calls,
  create_calls = create_calls,
  predicted_path = predicted_path,
  note_exists = vim.uv.fs_stat(note_path) ~= nil,
  source_lines = vim.fn.readfile(tostring(Obsidian.dir / "Note.md")),
  other_lines = vim.fn.readfile(tostring(Obsidian.dir / "sub/Other.md")),
  uppercase_attachment = uppercase_attachment,
}
  ]]

  eq(0, result.enumeration_create_calls)
  eq(1, result.create_calls)
  eq(true, vim.endswith(result.predicted_path, "generated-Missing.md"))
  eq(true, result.note_exists)
  eq({
    "[[generated-Missing|Missing]]",
    "A [[generated-Missing|label]]",
    "![[PHOTO.PNG]]",
    "![[generated-Missing#Parent#Child|alias]]",
    "[block](generated-Missing.md#^id)",
  }, result.source_lines)
  eq({ "[[generated-Missing|Missing]]" }, result.other_lines)
  eq(true, result.uppercase_attachment.user_data.attachment)
  eq(true, result.uppercase_attachment.user_data.missing)
  eq(true, vim.endswith(result.uppercase_attachment.filename, "PHOTO.PNG"))
end

T["quick switch"]["scopes unresolved references and preserves uncached sort order"] = function()
  h.child_mock_vault_contents(child, {
    ["a/Index.md"] = "[[Missing]]",
    ["z/Index.md"] = "[[Missing]]\n[photo](photo%2Epng)",
    ["z/Other.md"] = "[[Missing]]",
  })
  h.child_setup_cache(child, { enabled = false })

  local result = h.child_await(
    child,
    [[
    local root = tostring(Obsidian.dir)
    assert(vim.uv.fs_utime(root .. "/z/Index.md", 100, 100))
    assert(vim.uv.fs_utime(root .. "/z/Other.md", 200, 200))
    Obsidian.opts.search.sort_by = "modified"
    Obsidian.opts.search.sort_reversed = true
    Obsidian.opts.new_notes_location = "current_dir"
    Obsidian.opts.attachments.folder = "./"
    require("obsidian.picker").select = function(entries)
      local paths, references, attachment = {}, {}, nil
      for _, entry in ipairs(entries) do
        if not entry.user_data.missing then
          paths[#paths + 1] = entry.text
        elseif entry.user_data.attachment then
          attachment = vim.fs.relpath(root, entry.filename)
        else
          references = vim.tbl_map(function(reference)
            return vim.fs.relpath(root, reference.filename)
          end, entry.user_data.references)
        end
      end
      done { paths = paths, references = references, attachment = attachment }
    end
    require("obsidian.picker").find_files {
      dir = root .. "/z",
      show_existing_only = false,
      show_attachments = true,
    }
  ]]
  )

  eq({ "z/Other", "z/Index" }, result.paths)
  eq({ "z/Index.md", "z/Other.md" }, result.references)
  eq("z/photo.png", result.attachment)
end

return T
