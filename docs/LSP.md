---
title: "LSP"
tags:
  - lsp
  - reference
---

See also: [[LSP-Progress]]

## Definition

There are three types of links supported:

- Internal Link
  - `[markdown note](markdown%20note.md)`
  - `[[wiki note]]`
- Attachment Link
  - `[image file](image%file.md)`
  - `[[image file]]`
- URI
  - `[uri](scheme:xyz)`

Bare Links in the wild like `https://nevoim.io`, `mailto:example@gmail.com` and `file:///home/username/.vimrc` are not supported, , to open them, use neovim default keymaps like `gx` and `gf`, or you can enclose them in markdown links.

Attachments and URIs are opened with neovim's default `vim.ui.open`, to customize the behavior, see [[Attachment#open]]

## Diagnostics

`obsidian-ls` answers `textDocument/diagnostic` for open Markdown notes. Warnings appear in Neovim's normal diagnostic list (`vim.diagnostic.open_float()` for the explanation). Default checks are local to the requested note:

| Code | Example | Repair |
| --- | --- | --- |
| `duplicate_block_id` | Two paragraphs end in ` ^draft` | Give one block its own ID so a block link can select it. |
| `duplicate_footnote` | Two lines start with `[^src]:` | Merge the definitions or relabel one and update its references. |
| `invalid_block_id` | `^bad_id` or `[[Note#^bad_id]]` | Use ASCII letters, digits and hyphens for a linkable block ID. |
| `local_fragment` | `[[#Old heading]]` or `![[#^gone]]` | Update the fragment or add the target to this note. Uses navigation's heading and block resolution. |
| `malformed_tag` | `tags: [1984, 'two words']`, `- #travel` in a tag list, or `#work//today` in prose | Supply actual tag names, not numbers or YAML comments; give each nested level a name. Unicode and emoji are fine. |
| `duplicate_property` | A second top-level `tags:` | Merge the values under one key. The message names the first line. |
| `deprecated_property` | `tag:`, `alias:` or `cssclass:` | Use `tags`, `aliases` or `cssclasses` for Obsidian's built-in behavior. |
| `property_list` | `aliases: Previous name` | Use a list for `tags`, `aliases` and `cssclasses`. |
| `unquoted_property_link` | `source: [[Book]]` | Use `source: "[[Book]]"` so YAML stores link text rather than a nested list. |
| `unclosed_frontmatter` | Opening `---` and properties, but no closing delimiter | Add `---` before the note body. A leading horizontal rule alone is not enough to warn. |
| `unclosed_comment` | An unmatched block comment starting a line with `%%` | Close it so the rest of the note remains visible in Reading view. |

Body checks skip code, comments and frontmatter recognized by the note parser. Property checks use the supported YAML reader, not a general YAML validator. Live reports read unsaved edits; they don't scan the vault, check URLs or flag uncreated notes, repeated headings, spelling or style.

Two more live rules are opt-in: `numeric_inline_tag` (`#1984` could be an issue number) and `undefined_footnote` (writers often add the definition later). See [[Diagnostic-design]] for the official Obsidian sources and the distinction between warnings, hints and highlighting.

Use `diagnostics = { enabled = false }` to turn off all rules, or configure them by name. A workspace override can disable or replace an individual rule. Extensions can export a rule function for the user to include in this map; no runtime registration is needed.

```lua
require("obsidian").setup {
  diagnostics = {
    rules = {
      duplicate_footnote = false, -- keep other defaults
      undefined_footnote = require("obsidian.diagnostics.rules").undefined_footnote,
      numeric_inline_tag = require("obsidian.diagnostics.rules").numeric_inline_tag,
      -- Example local convention: a literal placeholder title must be replaced.
      placeholder_title = function(ctx, report)
        if ctx.document.lines[1] == "# INSERT TITLE HERE" then
          report(require("obsidian.range").new(0, 2, 0, 19),
            "Replace the template title before publishing this note.")
        end
      end,
    },
  },
}
```

`ctx.bufnr` identifies the requested buffer (not necessarily the current buffer); `ctx.document` is its shared, read-only parsed snapshot. Call `report(range, message[, severity])` synchronously for each finding. Ranges are zero-based, half-open **byte** spans within the snapshot. Severity defaults to `vim.lsp.protocol.DiagnosticSeverity.Warning`. The map key becomes the LSP code; the source is `obsidian-ls`. Rules run by name and can emit zero findings. If one throws, its partial results are discarded; other rules still run. Don't retain `report`, mutate the document, start jobs or perform vault-wide searches in a rule.

### Workspace diagnostics (opt-in)

Set `diagnostics = { workspace = true }` in setup or in a workspace override, then restart the client. On **Neovim 0.12+**, in a vault note:

```vim
:lua vim.lsp.buf.workspace_diagnostics({ client_id = vim.lsp.get_clients({ bufnr = 0, name = 'obsidian-ls' })[1].id })
```

The pull is asynchronous. Once it finishes, `:lua vim.diagnostic.setqflist()` lists diagnostics including notes you have never opened. There is no `:Obsidian check links` command; plain `:Obsidian check` is unchanged. Neovim 0.11 supports the open-document check but lacks the native workspace-pull UI.

The MVP has **one cross-file warning**, `broken_relative_link`. In a `.md` note, `[plan](./notes/Plan.md#Next)` warns on the path if the file is missing on disk. It checks only explicit `./` and `../` Markdown destinations ending in `.md` inside the vault, including percent-encoded filenames. It does not flag future wikilinks, infer aliases, check remote URLs or validate headings in another file.

The server reads unsaved text for loaded sources and scans other notes in batches without opening them. Hidden, gitignored, configured ignored paths, template folders and nested vaults are skipped. A watched `.md` file change requests a coalesced refresh on clients that support it. On 0.12.0 a closed note updates on workspace refresh; an already-open note can need its next document pull (e.g. an edit) after its target changes.

## Rename

Use `vim.lsp.buf.rename()` or default neovim mapping `grn` to rename the element under the cursor and update all references across your vault. On plain text it answers "Nothing to rename".

| Under the cursor                             | What is renamed                                                                                                                               |
| -------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------- |
| A link to a note                             | The linked note, and every link to it                                                                                                         |
| A block id `^id`, or `[[#^id]]`              | The id and every `[[Note#^id]]`, `![[Note#^id]]`, `[[#^id]]`, `[x](Note.md#^id)` (letters, digits and `-` only)                               |
| A heading (ATX or setext), or `[[#Heading]]` | The heading text, keeping its level or underline, and every link component naming it, in the style it was written (text, slug or URL-encoded) |
| A footnote `[^name]`                         | The definition and every reference in the same note                                                                                           |
| A tag `#a/b`, inline or in `tags:`           | The tag and every tag below it (`a/b/c`) in the whole vault. Renaming onto an existing tag merges the two                                     |
| A link to an attachment                      | The attachment file and every reference to it, keeping its extension when the new name has none                                               |

A block id or heading that already exists in the note is refused, and so is a heading that is not unique in the note. After a tag merge a note can list the same tag twice in its frontmatter. Only renaming a note or an attachment renames a file, and no rename adds frontmatter fields.

To rename the note of the current buffer, wherever the cursor is, use `:Obsidian rename [NEWNAME]`.

## Auto Rename

When a `.md` file is renamed (e.g. via a file explorer or `:mv`), the LSP server detects the rename and updates all links pointing to that note across your vault.

By default you will be prompted to confirm before links are updated. To apply updates automatically without confirmation, set:

```lua
require("obsidian").setup {
  link = {
    auto_update = true,
  },
}
```

## Code Actions

obsidian.nvim exposes a small set of LSP code actions for common note operations. You can trigger them using your normal LSP code action keymap, by default neovim maps `vim.lsp.buf.code_action` to `gra`.

Available actions:

- Normal mode:
  - Add file property (`add_property`)
  - Add attachment from folder, filepath or url (`add_attachment`)
  - Start/stop recording audio as attachment (`toggle_recording`, title changes with recording state)
  - Insert template at cursor (`insert_template`, requires templates enabled)
  - Move current note to another folder (`move_note`)
  - Delete current note (`delete_note`)
  - Merge current note into another note (`merge_note`)
  - Start presentation (`start_presentation`, requires slides enabled)
  - List unlinked outgoing mentions in the current note, grouped by target note (`link_suggestions`, requires cache)
  - List unlinked incoming mentions of the current note in other notes (`backlink_suggestions`, requires cache)
  - Insert internal link at cursor (`insert_link`)
  - Remove the link under the cursor, preserving its display text (`unlink`)
  - Insert tag at cursor (`insert_tag`)
  - Add tag to frontmatter (`add_tag`)
  - Link word under cursor to an existing note (`link`)
  - Link word under cursor to a new note (`link_new`)
- Visual mode:
  - Link selection as name for an existing note (`link`)
  - Link selection as name for a new note (`link_new`)
  - Extract selected text to a new note (`extract_note`)

### Code Action API

You can register custom code actions via `require("obsidian").code_action` module.

API:

- `require("obsidian").code_action.add(opts)`, and `opts` field have following fields:
  - `name`: command id (snake_case recommended).
  - `title`: text shown in the code action picker, or a function that receives the current note and returns the text.
  - `fn`: function invoked when the action is executed.
  - `cond` (optional): a filter function that gets the current note object and determines whether the action is listed.
  - `arguments` (optional): a function returning an array of arguments for `fn`. It receives the note and the LSP code-action request.
- `require("obsidian").code_action.del(name)` removes the menu entry and its custom handler. If the handler replaced a built-in command, the built-in command is restored (not the menu entry).

For commands that do not need a menu entry (for example, inlay-hint handlers), use `require("obsidian").register_lsp_command(name, fn)`. Use the bare name to register and `obsidian.<name>` in the LSP payload. Registration returns an unregister function; use a unique name, since the last registration for an ID wins.

Only built-in LSP commands and registered custom handlers are executable through `workspace/executeCommand`. Other Lua actions can still be called directly from Lua.

## See also

[[Completion]] · [[Actions]] · [[LSP-Progress]]
