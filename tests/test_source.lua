local h = dofile "tests/helpers.lua"
local T, child = h.child_vault {
  pre_case = [[
    root = tostring(Obsidian.dir)
    source = require "obsidian._source"
    search = require "obsidian.search"
    function edit(name, lines)
      local path = vim.fs.joinpath(root, name)
      vim.cmd.edit(vim.fn.fnameescape(path))
      local buf = vim.api.nvim_get_current_buf()
      if lines then vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines) end
      return path, buf
    end
  ]],
}

T["Note.get reads the same draft by buffer or path without opening a file"] = function()
  child.lua [[
    local Note = require "obsidian.note"
    local path = root .. "/target.md"
    vim.fn.writefile({ "# Disk" }, path)
    assert(Note.get(path).contents[1] == "# Disk" and vim.fn.bufnr(path) == -1)
    local _, buf = edit("target.md", { "# Draft" })
    assert(Note.get(0).bufnr == buf)
    assert(Note.from_buffer().contents[1] == "# Draft")
    vim.cmd.enew()
    for _, src in ipairs { buf, path, Obsidian.dir / "target.md" } do
      local note = Note.get(src, { collect_sections = true })
      assert(note.bufnr == buf and note.sections[2].header == "Draft")
    end
    assert(Note.get(path, { disk_only = true }).contents[1] == "# Disk")
    assert(Note.from_file(path).contents[1] == "# Disk")
  ]]
end

T["footnote queries prefer a hidden draft and never load a path"] = function()
  child.lua [[
    local obs = require "obsidian"
    local path = root .. "/target.md"
    vim.fn.writefile({ "[^disk]: original" }, path)
    assert(obs.note.footnotes(path)[1].id == "disk")
    assert(vim.fn.bufnr(path) == -1)
    local _, buf = edit("target.md", { "[^draft]: changed" })
    edit("other.md", { "[^other]" })
    assert(obs.note.footnotes(0)[1].id == "other")
    for _, src in ipairs { path, buf } do
      assert(obs.markdown.footnote.at(src, { row = 0, col = 2 }).id == "draft")
      assert(obs.note.footnotes(src)[1].text == "changed")
    end
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "" })
    assert(#obs.note.footnotes(path) == 0)
  ]]
end

T["footnote prompts capture buffer zero and recheck definitions after input"] = function()
  child.lua [[
    local obs = require "obsidian"
    local path, buf = edit("source.md", { "[^src]" })
    obs.api.input = function()
      edit("other.md", { "untouched" })
      return "draft"
    end
    obs.note.create_footnote { id = "src", bufnr = 0 }
    assert(obs.note.footnotes(buf)[2].text == "draft" and vim.fn.filereadable(path) == 0)
    assert(vim.api.nvim_get_current_line() == "untouched")
    obs.api.input = function()
      vim.api.nvim_buf_set_lines(buf, -1, -1, true, { "[^new]: concurrent" })
      return "another"
    end
    obs.note.create_footnote { id = "new", bufnr = buf }
    local defs = obs.note.footnotes(buf, { id = "new" })
    assert(#defs == 1 and defs[1].text == "concurrent")
    obs.api.input = function() return nil end
    obs.note.create_footnote { id = "cancel", bufnr = buf }
    assert(#obs.note.footnotes(buf, { id = "cancel" }) == 0)
  ]]
end

T["interactive footnotes support direct mappings without completion side effects"] = function()
  child.lua [[
    local obs = require "obsidian"
    local _, buf = edit("source.md", { "claim[^src]" })
    local prompts = {}
    obs.api.input = function(prompt)
      prompts[#prompts + 1] = prompt
      return #prompts == 1 and "src" or "content"
    end
    obs.note.create_footnote()
    assert(vim.deep_equal(prompts, { "Footnote id", "[^src]" }))
    assert(obs.note.footnotes(buf)[2].text == "content")
    assert(vim.deep_equal(vim.api.nvim_win_get_cursor(0), { 1, 0 }))
    require("obsidian.picker").select = function(defs, _, choose) choose { defs[1] } end
    obs.note.pick_footnote()
    assert(vim.deep_equal(vim.api.nvim_win_get_cursor(0), { 3, 0 }))
  ]]
end

T["footnote creation stops when the prompt's buffer is renamed"] = function()
  child.lua [[
    local obs = require "obsidian"
    local _, buf = edit("source.md", { "claim[^src]" })
    obs.api.input = function()
      vim.api.nvim_buf_set_name(buf, root .. "/renamed.md")
      return "not for this note"
    end
    obs.note.create_footnote { id = "src" }
    assert(vim.api.nvim_buf_line_count(buf) == 1)
  ]]
end

T["a delayed footnote completion ignores a deleted buffer"] = function()
  child.lua [[
    local _, buf = edit("source.md", { "claim[^src]" })
    edit("current.md", { "unchanged" })
    vim.api.nvim_buf_delete(buf, { force = true })
    require("obsidian.api").input = function() error("unexpected prompt") end
    require("obsidian.completion.footnotes").create("src", buf, { 1, 5 })
    assert(vim.deep_equal(vim.api.nvim_buf_get_lines(0, 0, -1, false), { "unchanged" }))
  ]]
end

T["document symbols use the requested draft, not the current buffer"] = function()
  child.lua [[
    local path, buf = edit("target.md", { "# Draft" })
    edit("current.md", { "# Current" })
    local params = { textDocument = { uri = require("obsidian.compat").uri.from_buf(buf) } }
    local symbols
    require("obsidian.lsp.handlers.document_symbol")(params, function(_, result) symbols = result end)
    assert(#symbols == 1 and symbols[1].name == "# Draft" and symbols[1].filename == path)
  ]]
end

T["single-letter tags are discoverable without loading their file"] = function()
  child.lua [[
    vim.fn.writefile({ "#a and #b" }, root .. "/disk.md")
    assert(#search.find_tags("a") == 1)
    assert(vim.fn.bufnr(root .. "/disk.md") == -1)
  ]]
end

T["drafts are immutable revisions scoped to ordinary visible notes"] = function()
  child.lua [[
    vim.fn.writefile({ "skip.md" }, root .. "/.gitignore")
    edit("skip.md", { "ignored" })
    edit("templates/t.md", { "template" })
    edit(".obsidian/config.md", { "config" })
    edit("scratch.md")
    vim.bo.buftype = "nofile"
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "scratch" })
    local path, buf = edit("new [1].md", { "# First" })
    local drafts = source.overlays(root)
    assert(vim.tbl_count(drafts) == 1)
    local first = assert(drafts[path])
    assert(first.document == source.document(path))
    assert(first:row() == source.overlays(root)[path]:row())
    assert(first:note():parsed_document() == first.document)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "# Second" })
    local second = source.overlays(root)[path]
    assert(second ~= first and first:note().contents[1] == "# First")
    assert(second:row().headings[1].header == "Second")
    vim.api.nvim_buf_set_name(buf, root .. "/renamed.md")
    assert(not source.overlays(root)[path])
    assert(source.overlays(root)[root .. "/renamed.md"]:note().id == "renamed")
    vim.api.nvim_buf_delete(buf, { force = true })
    assert(not next(source.overlays(root)))
  ]]
end

T["semantic queries replace disk matches and include hidden never-written buffers"] = function()
  child.lua [=[
    vim.fn.writefile({ "---", "aliases: [OldAlias]", "---", "[[Old]]" }, root .. "/saved.md")
    local disk = require("obsidian.note").get(root .. "/saved.md")
    local saved, buf = edit("saved.md", { "---", "aliases: [FreshAlias]", "---", "# Fresh", "[[New]]" })
    local new = edit("draft.md", { "# Brand new", "`[[New]]`", "  [[New]]", "#tag" })
    assert(not require("obsidian.note").get(new):exists())
    vim.cmd.enew()
    assert(#search.find_notes("OldAlias") == 0)
    local alias = assert(search.resolve_note("freshalias")[1])
    assert(alias.bufnr == buf and alias:resolve_anchor_link("#fresh").line == 4)
    assert(search.resolve_note("draft")[1].contents[1] == "# Brand new")
    assert(#search.find_notes("") == 2)
    assert(#search.find_tags("tag", { search = { sort = false } }) == 1)
    assert(#search.find_backlinks(nil, { refs = { "Old" } }) == 0)
    local links = search.find_backlinks(nil, { refs = { "New" } })
    assert(#links == 2 and tostring(links[1].path) == new and links[1].line == 3 and links[1].start == 2)
    assert(tostring(links[2].path) == saved and links[2].line == 5)
    assert(disk.aliases[1] == "OldAlias" and disk:links()[1].link == "[[New]]")
    assert(not vim.uv.fs_stat(new) and vim.bo[buf].modified)
  ]=]
end

T["a cold index never promotes drafts to its disk base"] = function()
  child.lua [[
    local function blocks(query)
      return require("obsidian.async").block_on(function(done) search.find_blocks_async(query, done) end)
    end
    vim.fn.writefile({ "Disk #old" }, root .. "/target.md")
    local path, buf = edit("target.md", { "Draft #live" })
    assert(#blocks("Draft") == 1 and #blocks("Disk") == 0)
    assert(#search.find_tags("old") == 0)
    vim.fn.writefile({ "External #new" }, path)
    require("obsidian.lsp.watchfiles").handle { { path = path, type = "changed" } }
    assert(#blocks("Draft") == 1 and #search.find_tags("live") == 1)
    vim.api.nvim_buf_delete(buf, { force = true })
    assert(#blocks("Draft") == 0 and #blocks("External") == 1)
    assert(#search.find_tags("live") == 0 and #search.find_tags("new") == 1)
  ]]
end

T["an explicit plugin save advances warm indexes before the draft is unloaded"] = function()
  h.child_mock_vault_contents(child, { ["target.md"] = "#before" })
  h.child_setup_cache(child)
  child.lua [[
    local cache = require "obsidian.cache"
    local path, buf = edit("target.md", { "#after" })
    assert(#search.find_tags("after") == 1 and cache.notes.get(path).tags[1] == "before")
    require("obsidian.note").get(path):save { insert_frontmatter = false }
    assert(not vim.bo[buf].modified and not source.overlays(root)[path])
    vim.api.nvim_buf_delete(buf, {})
    assert(cache.notes.get(path).tags[1] == "after")
    assert(#search.find_tags("after") == 1 and #search.find_tags("before") == 0)
  ]]
end

T["metadata consumers see drafts without mutating persistent rows"] = function()
  h.child_mock_vault_contents(child, { ["target.md"] = "---\naliases: [Before]\n---" })
  h.child_setup_cache(child)
  child.lua [=[
    local cache = require "obsidian.cache"
    local suggestions = require "obsidian.note.link_suggestion"
    local path = root .. "/target.md"
    local generation = cache.generation()
    local target = require("obsidian.note").get(path)
    assert(#suggestions.symbols_for_path(path) == 2)
    edit("target.md", { "---", "aliases: [After]", "state: draft", "---" })
    local new = edit("new.md", { "[[target]]", "After" })
    local rows = source.rows(root)
    assert(rows[path].properties.state == "draft" and rows[new].links_out[1].target == "target")
    assert(target:status().backlinks == 1)
    local symbols = suggestions.symbols_for_path(path)
    assert(vim.iter(symbols):any(function(s) return s.text == "After" end))
    assert(not vim.iter(symbols):any(function(s) return s.text == "Before" end))
    local mentions = require("obsidian.async").block_on(function(done)
      search.find_backlinks_suggestions_async(target, {}, done)
    end)
    assert(#mentions == 1 and mentions[1].path == new and mentions[1].suggestion.text == "After")
    assert(cache.notes.get(path).aliases[1] == "Before" and not cache.notes.find(new))
    assert(cache.generation() == generation and not vim.uv.fs_stat(new))
  ]=]
end

return T
