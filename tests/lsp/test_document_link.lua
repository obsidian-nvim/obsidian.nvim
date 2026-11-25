local h = dofile "tests/helpers.lua"
local T, child = h.child_vault()
local eq = MiniTest.expect.equality

local function run_document_link()
  local response = h.child_await(
    child,
    [[
      local handler = require "obsidian.lsp.handlers.document_link"
      handler({
        textDocument = { uri = vim.uri_from_bufnr(0) },
      }, function(err, res)
        done({ error = err, links = res })
      end)
    ]],
    { desc = "documentLink response", timeout = 2000 }
  )
  eq(nil, response.error)
  return response.links
end

T["resolves every link in the document"] = function()
  vim.fn.mkdir(tostring(child.Obsidian.dir / "notes"), "p")
  vim.fn.mkdir(tostring(child.Obsidian.dir / "attachments"), "p")
  local files = h.mock_vault_contents(child.Obsidian.dir, {
    ["notes/target.md"] = "# target",
    ["attachments/img.png"] = "",
    ["doc.md"] = "# ref\n[[notes/target]]\n  [label](./notes/target.md)\n![alt](attachments/img.png)\nhttps://example.com\n[^1]",
  })

  child.cmd("edit " .. files["doc.md"])

  eq({
    {
      range = { start = { line = 1, character = 0 }, ["end"] = { line = 1, character = 16 } },
      target = vim.uri_from_fname(files["notes/target.md"]),
    },
    {
      range = { start = { line = 2, character = 2 }, ["end"] = { line = 2, character = 28 } },
      target = vim.uri_from_fname(files["notes/target.md"]),
    },
    {
      range = { start = { line = 3, character = 0 }, ["end"] = { line = 3, character = 27 } },
      target = vim.uri_from_fname(files["attachments/img.png"]),
    },
  }, run_document_link())
end

T["resolves each distinct target asynchronously and preserves document order"] = function()
  local files = h.child_mock_vault_contents(child, {
    ["source/doc.md"] = table.concat({
      "[[Cross Vault]]",
      "[[Local]]",
      "[duplicate](Cross%20Vault#heading)",
      "[[Missing]]",
      "[[Cross Vault#^block|label]]",
      "[[Missing#heading]]",
      "[[#in-file]]",
      "[[Second Alias]]",
    }, "\n"),
    ["source/Local.md"] = "# Near",
    ["elsewhere/Local.md"] = "# Far",
    ["elsewhere/Cross Vault.md"] = "# Cross Vault",
    ["elsewhere/another.md"] = "---\naliases: [Second Alias]\n---\n# Another",
  })
  child.cmd("edit " .. files["source/doc.md"])
  child.lua [[
    require("obsidian.async").block_on = function()
      error("documentLink must not wait on the synchronous resolver")
    end
    local system = vim.system
    _G.document_link_rg_calls = 0
    vim.system = function(cmd, ...)
      if cmd[1] == "rg" then
        document_link_rg_calls = document_link_rg_calls + 1
      end
      return system(cmd, ...)
    end
  ]]

  local links = run_document_link()
  eq(
    { 0, 1, 2, 4, 7 },
    vim.tbl_map(function(item)
      return item.range.start.line
    end, links)
  )
  eq(
    {
      files["elsewhere/Cross Vault.md"],
      files["source/Local.md"],
      files["elsewhere/Cross Vault.md"],
      files["elsewhere/Cross Vault.md"],
      files["elsewhere/another.md"],
    },
    vim.tbl_map(function(item)
      return vim.uri_to_fname(item.target)
    end, links)
  )
  eq(4, child.lua_get "document_link_rg_calls") -- Three content searches, one shared file listing.
end

T["returns empty for documents without links"] = function()
  local files = h.mock_vault_contents(child.Obsidian.dir, {
    ["plain.md"] = "# no links here",
  })

  child.cmd("edit " .. files["plain.md"])

  eq({}, run_document_link())
end

T["resolves links in unloaded buffers"] = function()
  vim.fn.mkdir(tostring(child.Obsidian.dir / "notes"), "p")
  local files = h.mock_vault_contents(child.Obsidian.dir, {
    ["notes/target.md"] = "# target",
    ["unloaded.md"] = "[[notes/target]]",
  })

  local res = h.child_await(
    child,
    ([[
      local handler = require "obsidian.lsp.handlers.document_link"
      handler({ textDocument = { uri = %q } }, function(_, res)
        done(res)
      end)
    ]]):format(vim.uri_from_fname(files["unloaded.md"])),
    { desc = "documentLink response for unloaded buffer", timeout = 2000 }
  )

  eq({
    {
      range = { start = { line = 0, character = 0 }, ["end"] = { line = 0, character = 16 } },
      target = vim.uri_from_fname(files["notes/target.md"]),
    },
  }, res)
end

return T
