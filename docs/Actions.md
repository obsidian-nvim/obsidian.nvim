---
title: "Actions"
tags:
  - navigation
  - actions
---

See [LSP code actions](LSP.md#code-actions) for actions exposed via the LSP interface.

| name                   | mode     | description                                                  | arguments                    |
| ---------------------- | -------- | ------------------------------------------------------------ | ---------------------------- |
| `follow_link`          | `n`      | Open the link under the cursor.                              | `link`                       |
| `nav_link`             | `n`      | Navigate to next/previous link.                              | `direction`, `include_hints` |
| `smart_action`         | `n`      | Context-aware action on the cursor.                          |                              |
| `fold_cycle`           | `n`      | Cycle a heading or toggle Properties. See [[Folding]].       |                              |
| `fold_cycle_global`    | `n`      | Cycle the window's outline view. See [[Folding]].             |                              |
| `new`                  | `n`      | Create a new note.                                           | `id`                         |
| `new_from_template`    | `n`      | Create a new note from a template.                           | `id`, `template`             |
| `unique_note`          | `n`      | Create a unique note.                                        | `timestamp`                  |
| `unique_link`          | `n`      | Create and insert a unique note link.                        | `timestamp`                  |
| `add_property`         | `n`      | Add frontmatter property.                                    |                              |
| `insert_template`      | `n`      | Insert a template at cursor.                                 | `name`                       |
| `rename`               | `n`      | Rename current note.                                         | `name`                       |
| `move_note`            | `n`      | Move current note to another folder.                         |                              |
| `delete_note`          | `n`      | Delete current note.                                         |                              |
| `merge_note`           | `n`      | Merge current note into another note.                        | `dst_note`                   |
| `start_presentation`   | `n`      | Start slide presentation.                                    | `buf`                        |
| `workspace_symbol`     | `n`      | Search notes, aliases, and headings.                         | `query`                      |
| `insert_link`          | `n`      | Pick a note and insert its link.                             | `query`                      |
| `search_tags`          | `n`      | Search notes by tag.                                         | `tags`                       |
| `insert_tag`           | `n`      | Pick and insert a tag.                                       |                              |
| `add_tag`              | `n`      | Pick and add tag to current note.                            |                              |
| `toggle_checkbox`      | `n`, `v` | Toggle (cycle) checkbox state.                               | `start_lnum`, `end_lnum`     |
| `set_checkbox`         | `n`, `v` | Set to specific checkbox state.                              | `state`                      |
| `link_suggestions`     | `n`      | Pick unlinked outgoing mentions to link.                     |                              |
| `backlink_suggestions` | `n`      | Pick unlinked incoming mentions to link.                     |                              |
| `link`                 | `n`, `v` | Link cursor word or selection to an existing note.           | `range`, `bufnr`             |
| `link_inline`          | `n`, `v` | Wrap text in a wiki link and trigger completion, without a picker. | `range`, `bufnr`       |
| `unlink`               | `n`      | Replace a link with its display text.                        | `bufnr`, `position`          |
| `link_new`             | `n`, `v` | Create a note and link cursor word or selection.             | `title`                      |
| `extract_note`         | `v`      | Move selection to a new note.                                | `title`                      |
| `increment`            | `n`      | Scroll a note embed up; otherwise pass through `<C-a>`.       |                              |
| `decrement`            | `n`      | Scroll a note embed down; otherwise pass through `<C-x>`.     |                              |

## Inline linking

`link_inline` wraps the visual selection or the word under the cursor in `[[...]]`. If there is no word, it inserts `[[]]` at the cursor. It enters insert mode before the closing brackets and requests LSP completion. Multiline and blockwise selections are not supported.

For example, map it in normal and visual mode:

```lua
vim.keymap.set({ "n", "x" }, "<leader>ol", function()
  require("obsidian.actions").link_inline()
end, { desc = "Link inline" })
```

Completion requires an attached LSP client and a configured completion frontend. The action supports blink.cmp, nvim-cmp, and Neovim native LSP completion. Set `completion.min_chars = 0` to see note suggestions for an empty link. The optional range uses end-exclusive UTF-8 byte offsets, and `bufnr`, if supplied, must be the current buffer.

## See also

[[LSP]] · [[Keymaps]] · [[Commands]]
