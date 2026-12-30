local M = require "obsidian.unique"
local eq = MiniTest.expect.equality
local h = dofile "tests/helpers.lua"
local date = require "obsidian.date"
local Path = require "obsidian.path"

local T = h.temp_vault

T["create a unique note with timestamp"] = function()
  local timestamp = os.time()
  local note = M.new_unique_note(timestamp)
  local expected_id = date.format(timestamp, Obsidian.opts.unique_note.format)

  eq(expected_id, note.id)
  eq(true, vim.uv.fs_stat(tostring(note.path)) ~= nil)
end

T["create a unique note in specific folder"] = function()
  Obsidian.opts.unique_note.folder = "unique-notes"

  -- Create the folder
  Path.new(Obsidian.dir / "unique-notes"):mkdir()

  local note = M.new_unique_note()

  eq(true, tostring(note.path):find "unique%-notes" ~= nil)
end

T["create a unique note in an explicit directory"] = function()
  local dir = Obsidian.dir / "nested-vault" / "unique-notes"
  dir:mkdir { parents = true }

  local note = M.new_unique_note(os.time(), { dir = dir })

  eq(dir, note.path:parent())
end

T["create a unique note with specific template"] = function()
  Obsidian.opts.unique_note.template = "unique"

  -- Create template file
  h.write("# Unique Note Template\n{{title}}", Obsidian.dir / "templates" / "unique.md")

  local note = M.new_unique_note()
  local content = table.concat(h.read(note.path), "\n")

  eq(true, content:find "Unique Note Template" ~= nil)
end

T["use next available timestamp"] = function()
  -- Default format is "YYYYMMDDHHmm", smallest unit is minute
  local timestamp = os.time()
  local _note1 = M.new_unique_note(timestamp)
  local note2 = M.new_unique_note(timestamp)

  -- note2 should be 1 minute after note1
  local expected_id = date.format(timestamp + 60, Obsidian.opts.unique_note.format)
  eq(expected_id, note2.id)
end

T["use next available timestamp for format with non numeric"] = function()
  Obsidian.opts.unique_note.format = "YYYYMMDD-HHmmss"

  local timestamp = os.time()
  local _note1 = M.new_unique_note(timestamp)
  local note2 = M.new_unique_note(timestamp)

  -- Smallest unit is second, note2 should be 1 second after note1
  local expected_id = date.format(timestamp + 1, "YYYYMMDD-HHmmss")
  eq(expected_id, note2.id)
end

T["create multiple unique notes in sequence"] = function()
  -- Default format "YYYYMMDDHHmm", increment by minutes
  local timestamp = os.time()
  local note1 = M.new_unique_note(timestamp)
  local note2 = M.new_unique_note(timestamp)
  local note3 = M.new_unique_note(timestamp)

  local expected_id1 = date.format(timestamp, Obsidian.opts.unique_note.format)
  local expected_id2 = date.format(timestamp + 60, Obsidian.opts.unique_note.format)
  local expected_id3 = date.format(timestamp + 120, Obsidian.opts.unique_note.format)

  eq(expected_id1, note1.id)
  eq(expected_id2, note2.id)
  eq(expected_id3, note3.id)
end

T["custom date format"] = function()
  Obsidian.opts.unique_note.format = "YYYYMMDD"

  local timestamp = os.time()
  local note = M.new_unique_note(timestamp)
  local expected_id = date.format(timestamp, "YYYYMMDD")

  eq(expected_id, note.id)
end

T["build a unique note without persisting it"] = function()
  local path = Obsidian.dir / "new-folder"
  local note = M.new_unique_note(os.time(), { dir = path, write = false, create_dir = true })
  eq(path, note.path:parent())
  eq(true, path:is_dir())
  eq(false, vim.uv.fs_stat(tostring(note.path)) ~= nil)
  note:write()
  eq(true, vim.uv.fs_stat(tostring(note.path)) ~= nil)
end

return T
