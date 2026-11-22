local h = dofile "tests/helpers.lua"
local T, child = h.child_vault()
local eq = MiniTest.expect.equality

for _, backend in ipairs { "scan", "cache" } do
  T[backend .. ": values and matching notes use the same labels"] = function()
    h.mock_vault_contents(child.Obsidian.dir, {
      ["a.md"] = "---\nlabels: [red, red, blue]\nflag: false\n---\n",
      ["b.md"] = "---\nlabels: red\n---\n",
    })
    if backend == "cache" then
      h.child_setup_cache(child)
    end

    local result = h.child_await(
      child,
      [[
        require("obsidian.properties").load(function(properties)
          local names = vim.tbl_map(function(note)
            return vim.fs.basename(note.path)
          end, properties.notes("labels", "red"))
          table.sort(names)
          done { properties.values("labels"), names, properties.values("flag"), properties.notes("labels", "green") }
        end)
      ]],
      { desc = "property catalog" }
    )
    eq({ { name = "blue", count = 1 }, { name = "red", count = 2 } }, result[1])
    eq({ "a.md", "b.md" }, result[2])
    eq({ { name = "false", count = 1 } }, result[3])
    eq({}, result[4])
  end
end

return T
