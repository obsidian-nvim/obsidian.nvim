# Agenda

`:Obsidian agenda` lists tasks from the active vault's daily notes in quickfix. Press `<CR>` on an entry to jump to its checkbox. The default view is the current week. Use `todo` to list unfinished tasks across all dates.

```vim
:Obsidian agenda
:Obsidian agenda week
:Obsidian agenda day 2026-05-29
:Obsidian agenda month
:Obsidian agenda year
:Obsidian agenda todo
```

The built-in resolver reads Markdown files whose paths match `daily_notes.date_format` under `daily_notes.folder` (or `notes_subdir`, then the vault root). A task without an explicit agenda date, deadline, or scheduled date inherits the date of its daily note.

```md
- [ ] Call Sam
- [ ] Pay rent @due(2026-06-01) #home
- [ ] Draft release notes @scheduled(2026-05-29) [#A]
- [ ] Buy groceries @2026-05-30
- [x] Submit taxes @done(2026-04-14)
```

Views hide completed tasks by default. To include them across all dates:

```lua
require("obsidian").setup {
  agenda = {
    default_view = "todo",
    views = { todo = { show_done = true } },
  },
}
```

## Custom task resolver

To use a different source, set `resolvers.agenda`. It receives the requested view and base date and calls `done(items)` synchronously or asynchronously. Each task needs a title; provide an absolute `path` and one-based `lnum` and `col` for a jump target.

```lua
require("obsidian").setup {
  resolvers = {
    agenda = function(ctx, done)
      local path = Obsidian.dir / "projects.md"
      done(require("obsidian.agenda.parser").parse_file(path))
    end,
  },
}
```
