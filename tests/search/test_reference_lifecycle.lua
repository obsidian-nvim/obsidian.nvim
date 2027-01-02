local h = dofile "tests/helpers.lua"
local T, child = h.child_vault()
local eq = MiniTest.expect.equality

local function exercise(cached, watch)
  local files = h.child_mock_vault_contents(child, {
    ["Source.md"] = "[Target](Target.md)",
    ["Merged.md"] = "start",
    ["folder/Other.md"] = "other",
  })
  child.lua("Obsidian.opts.file.watch = ...", { watch })
  child.lua [[
      Obsidian.opts.frontmatter.enabled = false
      Obsidian.opts.note_id_func = function(title) return title end
      require("obsidian.api").confirm = function() return "Yes" end
      actions = require "obsidian.actions"
      Note = require "obsidian.note"
      root = tostring(Obsidian.dir)
    ]]
  h.child_setup_cache(child, { enabled = cached, backend = "memory" })
  local function check(expected)
    eq(
      expected,
      h.child_await(
        child,
        [[
        require("obsidian.search.reference_index").get(root, { unresolved = true }, function(view)
          local missing = {}
          for _, item in ipairs(view.unresolved) do
            for _, ref in ipairs(item.references) do
              table.insert(missing, ("%s:%d:%s"):format(vim.fs.relpath(root, ref.filename), ref.lnum, item.target))
            end
          end
          table.sort(missing)
          done(missing)
        end)
      ]]
      )
    )
  end
  check { "Source.md:1:Target.md" }
  child.lua [=[
      note = Note.create { id = "Target" }
      note:save { content = { "[[Missing]]" }, insert_frontmatter = false }
    ]=]
  check { "Target.md:1:Missing" }
  if cached then
    eq(1, child.lua [[return require("obsidian.cache").notes.backlink_count(note)]])
  end
  child.cmd("edit " .. tostring(child.Obsidian.dir / "Target.md"))
  child.lua [[
      note = Note.from_buffer(0)
      note:rename("Renamed", {}, function(err) assert(not err, err) end)
    ]]
  h.child_wait(child, [[return note.id == "Renamed"]])
  eq({ "[Target](Renamed.md)" }, h.read(files["Source.md"]))
  check { "Renamed.md:1:Missing" }
  if cached then
    eq(1, child.lua [[return require("obsidian.cache").notes.backlink_count(note)]])
  end
  child.lua [[
      vim.b.obsidian_buffer = true
      require("obsidian.picker").select = function(_, _, callback)
        callback { { filename = root .. "/folder", text = "folder/" } }
      end
      actions.move_note()
    ]]
  h.child_wait(child, [[return vim.fn.readfile(root .. "/Source.md")[1] == "[Target](folder/Renamed.md)"]])
  check { "folder/Renamed.md:1:Missing" }
  child.lua [[actions.merge_note(Note.from_file(root .. "/Merged.md"))]]
  check { "Merged.md:3:Missing", "Source.md:1:folder/Renamed.md" }
  child.lua [[actions.delete_note()]]
  check { "Source.md:1:folder/Renamed.md" }
end

for _, cached in ipairs { true, false } do
  for _, watch in ipairs { true, false } do
    local name = ("create, rename, move, merge and delete; cache=%s, watch=%s"):format(
      tostring(cached),
      tostring(watch)
    )
    T[name] = function()
      exercise(cached, watch)
    end
  end
end

return T
