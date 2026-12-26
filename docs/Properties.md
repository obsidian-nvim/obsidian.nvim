---
title: "Properties"
tags:
  - frontmatter
  - completion
  - scripting
---

## Browse a vault

Use `:Obsidian properties` to pick a frontmatter key, a value, and then a matching note. Skip steps when you already know what you're looking for:

```vim
:Obsidian properties status
:Obsidian properties status in progress
```

Counts are **notes**, not occurrences. A note with `colors: [red, red, blue]` counts once for `red` and once for `blue`.

## Complete a value

Inside YAML [[Frontmatter]], [[Completion]] offers values as soon as you start a scalar or list item, regardless of `completion.min_chars`. Most values come from the same key in the note's vault. With `|` marking the cursor:

- `status: in|` can complete to `status: "in progress"`.
- `colors: [red, bl|]` can complete to `colors: [red, blue]`. It won't suggest `red` again.
- In a block list, complete after `-` or `- `, with or without indentation.
- Completing a bare `tags` or `aliases` value starts a list: `tags: ta|` becomes `tags: [ task ]`. The YAML formatter can then format the list. Inside an existing list, only the selected item changes.
- `tags: [work, |]` offers [[Tag|tags]] from both frontmatter and Markdown hashtags across the vault. Tags already in this note's frontmatter or body are skipped, even before saving. Matching ignores case.

Completion replaces the current scalar, not the rest of the line. Strings, numbers, and booleans keep their YAML types. The menu distinguishes `false` from `"false"`. IDs are excluded from value suggestions. Quoted keys, nested mappings, and multiline values aren't completion targets.

## Query properties from Lua

After setup, call `require("obsidian").properties.load(callback, opts)` once for a group of queries. The callback receives a snapshot of the selected workspace's saved properties. It may run immediately when the snapshot is ready; use the results **inside** the callback.

```lua
require("obsidian").properties.load(function(props)
  for _, item in ipairs(props.values("status")) do
    print(item.value, item.count)
  end
end)
```

| Query | Result |
| --- | --- |
| `props.keys()` | Entries with `name` and `count` |
| `props.values(key)` | Entries with `value` and `count`; list items are individual values |
| `props.notes(key)` | All notes with the key, each with `path` and `display_name` |
| `props.notes(key, value)` | Notes matching a string, number, or boolean exactly |
| `props.notes(key, predicate)` | Notes for which at least one value passes `predicate(value)` |

Queries return fresh lists; a missing key returns an empty list. Nulls aren't values. A note appears once even when several list items match. Note paths are absolute and sorted.

Pass `{ source_path = vim.api.nvim_buf_get_name(0) }` as the second argument to `load` to use the current note's vault instead of the selected workspace. The catalog uses the [[Cache|metadata cache]] when available. Otherwise it scans the vault once and reuses the results until a note change is reported. `{ refresh = true }` rebuilds the catalog from the current source.

## Example: send matching notes to quickfix

Add this to your Neovim configuration, then run `:NotesByStatus in progress`. Use `:cnext` and `:cprevious` to step through the notes.

```lua
local function notes_by_status(status)
  require("obsidian").properties.load(function(props)
    local items = {}
    for _, note in ipairs(props.notes("status", status)) do
      items[#items + 1] = { filename = note.path, lnum = 1, text = note.display_name }
    end
    if #items == 0 then
      vim.notify("No notes with status: " .. status)
      return
    end
    vim.fn.setqflist({}, " ", { title = "Status: " .. status, items = items })
    vim.cmd.copen()
  end)
end

vim.api.nvim_create_user_command("NotesByStatus", function(args)
  notes_by_status(args.args)
end, { nargs = "+" })
```

For a numeric property, try `props.notes("priority", function(v) return type(v) == "number" and v >= 3 end)` instead.
