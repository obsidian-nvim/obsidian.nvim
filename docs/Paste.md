Smart paste converts clipboard HTML to Markdown, saves clipboard images as attachments, turns bare URLs into Markdown links, and handles file paths dragged into Neovim from a terminal.

## HTML to markdown backends

HTML conversion is done by one of two external tools:

- [defuddle](https://github.com/kepano/defuddle) CLI (`npm install -g defuddle`), the library used by the Obsidian web clipper. Also extracts page metadata (title, author, description, ...) used for frontmatter.
- [pandoc](https://pandoc.org/) (`pandoc -f html -t gfm`).

By default the backend is auto-detected, preferring `defuddle` over `pandoc`. To pin one:

```lua
html = {
  backend = "pandoc", -- or "defuddle"
},
```

When the `defuddle` CLI is available, URL title fetching uses it locally instead of the `defuddle.md` web service.

## `:Obsidian paste`

Smart-pastes the system clipboard at the cursor:

In auto mode, the first applicable case wins:

- Image data: save it as an attachment and insert the image link.
- Bare HTTP(S) URL: ask whether to fetch its title for a Markdown link or insert the URL as-is.
- Local file path: ask whether to attach, embed, or link to the file.
- HTML (e.g. rich text from a browser): convert to Markdown without frontmatter.
- Otherwise: insert plain text.

An optional argument forces the kind: `:Obsidian paste image`, `:Obsidian paste html`, `:Obsidian paste url`, `:Obsidian paste text`.

The insertion point is recorded when the paste starts, so you can keep moving the cursor and editing while a title is fetched or HTML is converted.

Bind it to a key:

```lua
vim.keymap.set("n", "<leader>p", "<cmd>Obsidian paste<cr>", { desc = "Obsidian Smart Paste" })
```

## Scripting

`require("obsidian.paste").paste(opts)` uses the same behavior as `:Obsidian paste`. Pass options to override detection or select how a URL is inserted:

```lua
local paste = require("obsidian.paste").paste

-- Paste a bare URL as a Markdown link, without asking about the title.
paste { kind = "url", url_as = "link" }

-- Force HTML conversion with Pandoc.
paste { kind = "html", backend = "pandoc" }

-- Save a clipboard image to the configured attachment folder.
paste { kind = "image", name = "diagram" }
```

For images, use `path` instead of `name` to supply an exact destination, or `image_format` to override format detection. Image confirmation still follows `attachments.confirm_img_paste`.

## Automatic paste (drag and drop, `<C-S-V>`)

At setup, the plugin wraps `vim.paste` to handle terminal drag-and-drop and bracketed paste (`<C-S-V>`) in Obsidian buffers. It reads images and HTML only when the pasted text matches the system clipboard text, so a primary-selection paste isn't mistaken for clipboard content.

For a local file path (including shell-escaped paths and `file://` URIs), it offers:

- `Attach`: copy into the vault and insert a link.
- `Embed`: copy into the vault and insert an embed (`![[...]]`).
- `Link`: insert a `file://` link to the file in place, without copying.

Everything else (ordinary plain text, including multi-line plain text) is left untouched.

Guarded by `vim.g.obsidian_auto_paste`, set it to `false` (e.g. in your config, before obsidian.nvim initializes) to disable:

```lua
vim.g.obsidian_auto_paste = false
```

`:Obsidian paste_img [IMGNAME]` is kept for compatibility. Both `paste_img` and `paste image` read image data; use `:Obsidian paste` without a kind for clipboard text containing a file path or `file://` URI.
