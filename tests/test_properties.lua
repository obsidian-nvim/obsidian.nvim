local h = dofile "tests/helpers.lua"
local T, child = h.child_vault()
local eq = MiniTest.expect.equality

for _, backend in ipairs { "scan", "cache" } do
  T[backend .. ": values and matching notes use the same labels"] = function()
    h.mock_vault_contents(child.Obsidian.dir, {
      ["a.md"] = "---\nlabels: [red, red, blue]\nflag: false\n---\n",
      ["b.md"] = "---\nlabels: red\nnested:\n  child: hidden\n---\n",
      ["c.md"] = "---\n- not a property\n---\n",
    })
    if backend == "cache" then
      h.child_setup_cache(child)
    end

    local result = h.child_await(
      child,
      [[
        require("obsidian").properties.load(function(properties)
          local names = vim.tbl_map(function(note)
            return vim.fs.basename(note.path)
          end, properties.notes("labels", "red"))
          table.sort(names)
          done {
            keys = properties.keys(),
            labels = properties.values("labels"),
            names = names,
            flag = properties.values("flag"),
            missing = properties.notes("labels", "green"),
          }
        end)
      ]],
      { desc = "property catalog" }
    )
    eq({ { name = "flag", count = 1 }, { name = "labels", count = 2 } }, result.keys)
    eq({ { value = "blue", count = 1 }, { value = "red", count = 2 } }, result.labels)
    eq({ "a.md", "b.md" }, result.names)
    eq({ { value = false, count = 1 } }, result.flag)
    eq({}, result.missing)
  end
end

T["scripts can filter typed values, and returned notes are independent"] = function()
  h.child_mock_vault_contents(child, {
    ["a.md"] = "---\nreviewed: false\nscores: [1, 3, 5]\n---",
    ["b.md"] = '---\nreviewed: "false"\nscores: [2, 4]\n---',
  })
  local result = h.child_await(
    child,
    [[
      require("obsidian").properties.load(function(catalog)
        local notes = catalog.notes("reviewed")
        notes[1].path = "changed"
        local high = catalog.notes("scores", function(score) return score >= 3 end)
        done {
          all = #notes,
          boolean = catalog.notes("reviewed", false),
          string = catalog.notes("reviewed", "false"),
          high = vim.tbl_map(function(note) return note.display_name end, high),
          missing = catalog.values("missing"),
        }
      end)
    ]],
    { desc = "property filters" }
  )
  eq(2, result.all)
  eq({ { display_name = "a", path = tostring(child.Obsidian.dir / "a.md") } }, result.boolean)
  eq({ { display_name = "b", path = tostring(child.Obsidian.dir / "b.md") } }, result.string)
  eq({ "a", "b" }, result.high)
  eq({}, result.missing)
end

return T
