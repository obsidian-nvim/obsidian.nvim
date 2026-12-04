---
title: "Frontmatter"
tags:
  - configuration
  - metadata
---

- [Special keys](#special-keys)
- [Property types](#property-types)
- [Syntax](#syntax)
- [Example](#example)
- [Disabling frontmatter](#disabling-frontmatter)
- [Sorting frontmatter](#sorting-frontmatter)
- [Options](#options)
- [See also](#see-also)

obsidian.nvim reads YAML frontmatter at the top of a note (between `---` lines). It validates a small set of keys used by the plugin and leaves any other fields untouched as metadata.

## Special keys

- `id`: string or number
- `aliases`: string or list of strings
- `tags`: string or list of strings

Invalid types are ignored with a warning.

## Property types

On a top-level property, press `gra` and choose **Set vault property type** to select text, list (`multitext`), number, checkbox, date or date & time (`datetime`). This updates `.obsidian/types.json` in the note's vault, not the note itself. Existing values are not converted. Tags, aliases and CSS classes have built-in types and cannot be reassigned.

- LSP inlay hints show explicit declarations next to property keys.
- In Normal mode, press `<CR>` on a `checkbox` property to toggle `true` / `false` (empty starts at `true`). On a `date` property, `<CR>` opens a date picker starting at the current value or today. To use a calendar instead, configure [the date resolver](Resolvers.md#date-resolver).
- With daily notes enabled, `vim.lsp.buf.definition()` on a `YYYY-MM-DD` value declared as `date` opens the corresponding daily note, prompting before creating a missing note. Date properties do not count as backlinks.

`require("obsidian.frontmatter.types").list(0)` returns the current buffer's properties in source order, including unsaved edits. Each entry has a `key`, zero-based `row`, decoded YAML `value`, optional `type`, and `explicit` flag indicating whether the type was declared in the vault. Date-looking text alone does not imply a `date` type.

## Syntax

- See [Obsidian's docs on property format](https://help.obsidian.md/properties#Property+format)
- For multiline strings, use block `|` syntax to denote start of a multiline string

```yaml
description: |
  obsidian app is an electron app
  obsidian.nvim is a neovim plugin
```

## Example

```markdown
---
id: 2024-09-01
aliases:
  - "Weekly review"
tags: [work, planning]
status: draft
---
```

## Disabling frontmatter

If you do not want frontmatter parsing for a workspace, set `frontmatter.enabled = false`.

```lua
require("obsidian").setup {
  frontmatter = { enabled = false }, -- globally
  workspaces = {
    {
      path = "~/Documents/Notes",
      name = "Notes",
      overrides = {
        frontmatter = { enabled = false }, -- for this workspace
      },
    },
  },
}
```

Optionally `enabled` can also take a function that received the note filename and returns a boolean:

```lua
require("obsidian").setup {
  frontmatter = {
    enabled = function(path)
      if vim.endswith(tostring(path), ".qmd") then -- disables the frontmatter when it is quarto file
        return false
      end
      return true
    end,
  },
}
```

> [!Warning]
> this signature of this callback could change in the future.

## Sorting frontmatter

TODO:

## Options

```lua
---@class obsidian.config.FrontmatterOpts
---
--- Whether to enable frontmatter, boolean for global on/off, or a function that takes filename and returns boolean.
---@field enabled? (fun(fname: string?): boolean)|boolean
---
--- Function to turn Note attributes into frontmatter.
---@field func? fun(note: obsidian.Note): table<string, any>
--- Function that is passed to table.sort to sort the properties, or a fixed order of properties.
---
--- List of string that sorts frontmatter properties, or a function that compares two values, set to vim.NIL/false to do no sorting
---@field sort? string[] | (fun(a: any, b: any): boolean) | vim.NIL | boolean
frontmatter = {
  enabled = true,
  func = require("obsidian.builtin").frontmatter,
  sort = { "id", "aliases", "tags" },
}
```

## See also

[[Note]] · [[Tag]] · [[Template]]
