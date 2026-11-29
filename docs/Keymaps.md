---
title: "Keymaps"
tags:
  - editor
  - configuration
---

## Create new mapping

See: [[Autocmds]]

```lua
vim.api.nvim_create_autocmd("User", {
  pattern = "ObsidianNoteEnter",
  callback = function(ev)
    vim.keymap.set("n", "<leader>ch", "<cmd>Obsidian toggle_checkbox<cr>", {
      buffer = true,
      desc = "Toggle checkbox",
    })
  end,
})
```

Or with the callback module:

```lua
require("obsidian").setup {
  callbacks = {
    enter_note = function(note)
      vim.keymap.set("n", "<leader>ch", "<cmd>Obsidian toggle_checkbox<cr>", {
        buffer = true,
        desc = "Toggle checkbox",
      })
    end,
  },
}
```

## Remap default mapping

```lua
vim.api.nvim_create_autocmd("User", {
  pattern = "ObsidianNoteEnter",
  callback = function(ev)
    -- remove the default mappings
    vim.keymap.del("n", "<CR>", { buffer = true })
    vim.keymap.del("n", "<C-a>", { buffer = true })
    vim.keymap.del("n", "<C-x>", { buffer = true })
    vim.keymap.del("n", "]o", { buffer = true })
    vim.keymap.del("n", "[o", { buffer = true })

    -- add your own
    vim.keymap.set("n", "<leader><CR>", require("obsidian.api").smart_action, { buffer = true })
    vim.keymap.del("n", "]l", { buffer = true })
    vim.keymap.del("n", "[l", { buffer = true })
  end,
})
```

Or with the callback module like above.

## Action functions

The plugin provides the following remappable functions:
<!-- TODO: auto generate from inline docs? -->
<!-- TODO: move to Actions.md -->

- `smart_action`
  - If cursor is on a link, follow the link
  - If cursor is on a tag, show all notes with that tag in a picker
  - If cursor is on a checkbox, toggle the checkbox
  - If cursor is on a heading or in frontmatter, toggle the fold with `za` when folding is configured
- `fold_cycle` and `fold_cycle_global`
  - Cycle a heading, toggle Properties, or cycle the whole note with the opt-in outline folding source. See [[Folding]].
- `increment`
  - Scrolls a note embed under the cursor up; otherwise behaves like `<C-a>`
- `decrement`
  - Scrolls a note embed under the cursor down; otherwise behaves like `<C-x>`
- `nav_link ["next"|"prev"] [include_hints]`
  - Will navigate cursor to the next valid link in the buffer
  - If `include_hints` is `true` and the cache is enabled, link suggestion hints are included
- `outline_continue ["above"|"below"] ["i"|"n"]`
  - Continue Markdown lists. Set `outline = { enabled = true }` in setup to enable insert `<CR>` (at end of line) and normal `o`/`O` in Markdown and Quarto buffers, including files outside configured vaults. As with other default mappings, `vim.g.obsidian_default_keymap = false` disables the bindings.
  - New checkboxes are unchecked. `o` and `<CR>` increment an ordered marker; `O` copies it without renumbering the surrounding list. Continuing an empty item downward removes its checkbox or, if there is no checkbox, its list marker.
- `set_checkbox [state]`
  - If cursor is on a checkbox, set the state to the parameter given
  - If cursor is on a checkbox and no parameter was given, set the state to the next input
  - Note: Either given state or next input will have to be a valid choice in `Obsidian.ui.checkboxes` (if you didn't specify any you can check the [README configuration](https://github.com/obsidian-nvim/obsidian.nvim?tab=readme-ov-file#%EF%B8%8F-configuration) for the default list of them)
- `toggle_checkbox`
- `link`
- `link_new`
- `extract_note`
- `new_from_template`

For their implementation, see [obsidian.nvim/lua/obsidian/actions.lua at main · obsidian-nvim/obsidian.nvim](https://github.com/obsidian-nvim/obsidian.nvim/blob/main/lua/obsidian/actions.lua)

Example with remapping `nav_link`:

```lua
require("obsidian").setup {
  callbacks = {
    enter_note = function(note)
      local actions = require "obsidian.actions"
      vim.keymap.set("n", "<leader>;", actions.add_property, { buffer = true, desc = "Add frontmatter property" })
      vim.keymap.set("n", "<Tab>", function()
        actions.nav_link "next"
      end, { buffer = true, desc = "Go to next link" })
      vim.keymap.set("n", "<S-Tab>", function()
        actions.nav_link "prev"
      end, { buffer = true, desc = "Go to previous link" })
    end,
  },
}
```

## See also

[[Actions]] · [[Autocmds]] · [[Commands]]
