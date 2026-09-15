---
title: "Images"
tags:
  - editor
  - attachments
---

## Inline Image viewing

The only image viewing backend that is well tested and supported is [snacks.image](https://github.com/folke/snacks.nvim/blob/main/docs/image.md), and for extra info there's work being done that will give neovim an native [API rendering images](https://github.com/neovim/neovim/pull/31399), so eventually we will just move to that.

For proper image path resolving, add the following snippet to your snacks config, it will only affect markdown files in your vault:

(_API could could change in the future_)

```lua
require("snacks").setup {
  image = {
    resolve = function(path, src)
      local api = require "obsidian.api"
      if require("obsidian.filetypes").is_note(path) then
        return api.resolve_attachment_path(src)
      end
    end,
  },
}
```

Then you are good to go.

### Images in LSP hovers

The built-in LSP hover creates a scratch Markdown buffer. obsidian.nvim emits
`User ObsidianHover` after that buffer is created so image renderers can attach
to it without replacing the LSP hover handler:

```lua
vim.api.nvim_create_autocmd("User", {
  pattern = "ObsidianHover",
  callback = function(ev)
    local ok, image = pcall(require, "snacks.image")
    if ok then
      image.doc.attach(ev.data.buf)
    end
  end,
})
```

`ev.data` contains `buf`, `win`, and `source_buf`. The event is renderer
agnostic, so the same hook can later attach a native `vim.ui.img` renderer.
Attachments returned by hover are absolute paths, which avoids losing vault
context in the scratch buffer.

## Change image insert text

The default `opts.attachments.img_text_func` is trying to be 100% Obsidian compatible, and changes with `opts.link.style`.

See the implementation in `builtin.lua`.

You can override the default behavior, for example to always use markdown use the base name as the markdown display text, like:

```lua
require("obsidian").setup {
  attachments = {
    img_text_func = function(path)
      local name = vim.fs.basename(tostring(path))
      local encoded_name = require("obsidian.uri").encode(name)
      return string.format("![%s](%s)", name, encoded_name)
    end,
  },
}
```

The general principle to keep in mind is you want to use the encoded base name for compatibility for snacks.nvim and obsidian app.

## See also

[[Attachment]] · [[Embeds]] · [[Open]]
