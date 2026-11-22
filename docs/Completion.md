---
title: "Completion"
tags:
  - completion
  - lsp
---

## Plugin Completion

This plugin provides plugin-agnostic completion via in-process LSP, you only need to make sure you are triggering LSP completions in markdown buffers.

Inside YAML frontmatter, request LSP completion on a blank line or within a top-level, unquoted property name. The menu offers fields used in the vault plus `aliases`, `cssclasses`, `id`, and `tags`, excluding keys already present elsewhere in the current buffer. For example, accepting `status` at `sta|` inserts `status: `; at `sta|: done` it changes only the key. This completes fields, not their values. There is no special trigger character: use your completion client's word suggestions or invoke LSP completion manually.

Vault fields are loaded from the metadata cache when enabled. Otherwise the first field request searches the vault; subsequent requests reuse the field list until a note change invalidates it.

Reference completion supports Obsidian's vault-wide searches:

- `[[##query` searches headings across the vault.
- `[[^^query` searches blocks across the vault.

## Link targets

Ordinary `[[query` completion includes notes, aliases, attachments and unresolved targets by default, with or without the [[Cache]]. It shares a reference index with quick switch, but `quick_switch` settings only affect the picker.

- Type `[[pic` to link an attachment or `![[pic` to embed it. The inserted link respects your link style and path format. Duplicate filenames are qualified when using `shortest`.
- **Unresolved link** and **Unresolved attachment** show the same reference preview as quick switch: source paths, line and column numbers, and the original links. Accepting one only inserts a reference. The separate create-note suggestion is controlled by `completion.create_new`.
- On first use, completion returns available matches while the index builds unresolved targets in the background. Those targets appear on subsequent requests.

When metadata or a complete reference index is available, the completion engine receives the full candidate set for client-side fuzzy matching. Otherwise, the plugin searches for matching notes and reads their identifiers on demand. `completion.min_chars` controls when candidates first appear.

Vault-wide heading search also uses the metadata cache when it is enabled and ready, and otherwise falls back to the filesystem/ripgrep search path. Loaded buffers replace cached or on-disk data so unsaved headings can be completed. Heading and block searches remain query-filtered by obsidian.nvim because their candidate sets can be much larger than the note list.

For blink.cmp, if you have a dedicated `per_filetype` config for markdown, LSP completion will not attach, use:

```lua

require("blink.cmp").setup {
  sources = {
    -- NOTE: no need if you don't have custom markdown stuff
    per_filetype = {
      markdown = {
        "lsp", -- NOTE: explicitly enable lsp
        -- inherit_defaults = true, -- NOTE: if your defaults include lsp
        "dictionary",
      },
    },
  },
}
```

## Neovim Native Completion

To use completions without completion plugin, put this anywhere in your config before an obsidian buffer loads:

```lua
-- NOTE: you don't need this is you are on neovim 0.13 (nightly)
-- HACK: to trigger on every ASCII char
local chars = {}
for i = 32, 126 do
  table.insert(chars, string.char(i))
end

vim.api.nvim_create_autocmd("LspAttach", {
  callback = function(ev)
    local buf = ev.buf
    local client = vim.lsp.get_client_by_id(ev.data.client_id)
    if client and client.name == "obsidian-ls" then
      client.server_capabilities.completionProvider.triggerCharacters = chars -- HACK:
      vim.bo[buf].completeopt = "menuone,noselect,fuzzy,nosort" -- noselect to make sure no accidentally accept and create new notes, others are not strictly necessary, adjust to your taste, see `:h completeopt'
      vim.lsp.completion.enable(true, client.id, buf, { autotrigger = true })
    end
  end,
})
```

## See also

[[LSP]] · [[Link]] · [[Tag]]
