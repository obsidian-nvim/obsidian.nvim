# Hover

The Obsidian LSP provides note, section, block, tag, footnote, URL and attachment hovers. Note previews use the [`note_preview` resolver](Resolvers.md#note-preview-resolver); by default they show the note body or the linked section.

## Experimental editable hover

Enable the hover editor to replace `K` in vault buffers:

```lua
require("obsidian").setup {
  lsp = { hover = { editor = true } },
}
```

On an existing note link, `K` opens the actual note buffer in a floating window, positioned at the linked heading or block. Press `K` again from the same position to focus the float. Edit normally and use `:write` to save; changes are shared with any other windows showing that buffer. Close the float with `<C-w>q` or `:close`. Floats stay open when the cursor moves, so they can be used as small editors.

Other targets and unresolved links fall back to `vim.lsp.buf.hover()`. The editor is opt-in and does not change `vim.lsp.buf.hover()` globally or other clients' handlers. It replaces any existing buffer-local `K` mapping in vault buffers; set your own mapping after setup if you prefer another key. Editable hovers display the real buffer, not the output of the `note_preview` resolver. Scratch-buffer image integrations using `ObsidianHover` apply to ordinary LSP hovers, not these editor windows.
