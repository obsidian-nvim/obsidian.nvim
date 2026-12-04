---
title: "Resolvers"
tags:
  - developers
  - configuration
---

Resolvers are user-provided functions that choose or acquire input before an action continues.

They are different from `opts.callbacks`:

- `callbacks` observe lifecycle events after/during plugin work, and some have autocmd mirrors.
- `resolvers` are not hooks and do not emit autocmds. They receive context, then call `done()` with normalized data for the running action.

```lua
require("obsidian").setup {
  resolvers = {
    attachment = function(ctx, done)
      done { path = "/tmp/image.png" }
    end,

    date = function(ctx, done)
      done { timestamp = os.time(), precision = "day" }
    end,

    hints = function(ctx, done)
      done {}
    end,
  },
}
```

A resolver may be synchronous or asynchronous. Call `done(nil)` to cancel, or `done(nil, "message")` to fail with an error message.

## Attachment resolver

`opts.resolvers.attachment` is used by `require("obsidian.actions").add_attachment()` before the selected source is copied/downloaded and optionally inserted.

```lua
---@class obsidian.resolver.AttachmentCtx
---@field bufnr integer
---@field insert boolean|?
---@field source string|?
---@field cwd string
---@field vault_dir string
---@field intent string

---@class obsidian.resolver.AttachmentResult
---@field path string Local filepath, file URI, or URL accepted by `obsidian.attachment.add()`.
```

Example using an external picker:

```lua
require("obsidian").setup {
  resolvers = {
    attachment = function(ctx, done)
      require("my_picker").pick_file(function(path)
        if not path then
          done(nil)
          return
        end
        done { path = path }
      end)
    end,
  },
}
```

The built-in resolver keeps the default behavior: explicit file paths are used, directories open a file picker, missing sources prompt for a URL or filepath, and `http(s)` URLs are passed to the attachment API.

## Date resolver

`opts.resolvers.date` serves both `:Obsidian dailies` (`intent = "open_daily"`) and the smart action on a typed `date` property (`intent = "set_property"`). The latter supplies the note buffer, property key, and an optional timestamp for the current date. Selecting a date replaces the scalar, without opening or creating a daily note.

```lua
---@class obsidian.resolver.DateCtx
---@field intent string
---@field cadence string|?
---@field offset_start integer|?
---@field offset_end integer|?
---@field default_timestamp integer|?
---@field bufnr integer? Source note for set_property.
---@field key string? Property name for set_property.

---@class obsidian.resolver.DateResult
---@field timestamp integer Unix timestamp.
---@field precision string|?
---@field label string|?
---@field offset integer|?
```

Example using a calendar plugin:

```lua
require("obsidian").setup {
  resolvers = {
    date = function(ctx, done)
      require("calendar").pick_day(function(timestamp)
        done { timestamp = timestamp, precision = "day" }
      end)
    end,
  },
}
```

The built-in resolver keeps the default `:Obsidian dailies` picker UI.

## Hints resolver

`opts.resolvers.hints` builds the inlay hints for a note. Replacing it overrides the built-in link-suggestion hints.

```lua
---@class obsidian.resolver.HintsCtx
---@field bufnr integer
---@field note obsidian.Note
---@field range lsp.Range|?

---@alias obsidian.resolver.HintsResult lsp.InlayHint[]
```

The returned hints must be valid, serializable LSP inlay hints. Function-valued commands are not supported. Register the handler explicitly and reference it by command ID in the hint. Assigning a function to `obsidian.actions` no longer registers an LSP command.

```lua
require("obsidian").register_lsp_command("my_hint_action", function(argument)
  vim.notify(argument)
end)
```

Then use the `obsidian.` prefix in the resolver:

```lua
resolvers = {
  hints = function(ctx, done)
    done { {
      position = { line = 0, character = 4 },
      label = { {
        value = " ▶",
        command = {
          title = "Run hint action",
          command = "obsidian.my_hint_action",
          arguments = { "argument" },
        },
      } },
    } }
  end,
}
```

The built-in resolver returns link-suggestion hints for the requested range. In insert mode, hints update with document changes except while the cursor is in a built-in completion expression (`[[`, `#`, or `[^`). During completion, the previous hint result is reused and no resolver is started; hints resume when completion ends or the cursor leaves the expression. A debounced refresh also follows normal-mode edits (including undo), leaving insert mode, and saving the note. Accepting a hint triggers a refresh.

## Note preview resolver

`opts.resolvers.note_preview` renders the preview/documentation lines shown for a note, currently as documentation of LSP completion items (wiki links, headings, blocks, and "create new note" entries). Later features like hover or picker previews can reuse it with a different `ctx.scope`.

```lua
---@class obsidian.resolver.NotePreviewCtx
---@field scope string e.g. "lsp.completion"
---@field note obsidian.Note
---@field label string|?
---@field anchor obsidian.note.HeaderAnchor|?
---@field block obsidian.note.Block|?

---@alias obsidian.resolver.NotePreviewResult string Markdown documentation.
```

The built-in resolver shows the note's path, then a `**title:**` line resolved from the frontmatter `title` (if set) or the first H1, followed by the id, aliases, and tags. It also shows the resolved link and the linked anchor/block when present. The H1 is read from the note's sections or already-loaded contents, falling back to cached heading metadata. Preview resolution never reads the note from disk; `note.sections` is present only when full sections were collected.

Documentation is resolved lazily: completion items carry an opaque `data` payload and the LSP `completionItem/resolve` request renders it through this resolver only for the item a client actually previews. When a custom resolver cancels or fails, the item falls back to the built-in rendering. As with all resolvers, `done` must eventually be called exactly once: the resolve response will never be sent otherwise, and clients that defer item acceptance until resolution (e.g. Neovim's built-in completion) will also not execute the item's command until then.

Example adding the creation date from frontmatter:

```lua
require("obsidian").setup {
  resolvers = {
    note_preview = function(ctx, done)
      local created = ctx.note.metadata and ctx.note.metadata.created
      local base = require("obsidian.resolvers").default_note_preview(ctx)
      if created then
        done(base .. "\n**created:** " .. tostring(created))
      else
        done(base)
      end
    end,
  },
}
```

Recipe: a `**preview:**` snippet fallback for notes without a title. The default intentionally only resolves semantic titles; if you also want a snippet of the body text when a note has neither a frontmatter `title` nor an H1, add it yourself:

```lua
require("obsidian").setup {
  resolvers = {
    note_preview = function(ctx, done)
      local base = require("obsidian.resolvers").default_note_preview(ctx)
      local note = ctx.note
      -- rawget avoids triggering the lazy disk loader for cache-built notes.
      local contents = rawget(note, "contents")
      if base:find("**title:**", 1, true) or contents == nil then
        done(base)
        return
      end

      -- First ~80 chars of body text, skipping frontmatter, blank lines,
      -- code-fence markers, and headings.
      local parts = {}
      local first = note:parsed_document():body_start_row() + 1
      for i = first, #contents do
        local line = vim.trim(contents[i])
        if line ~= "" and not line:match "^```" and not line:match "^#+%s" then
          parts[#parts + 1] = line
          if #table.concat(parts, " ") >= 80 then
            break
          end
        end
      end

      local head = vim.trim(table.concat(parts, " "))
      if head == "" then
        done(base)
      elseif vim.fn.strchars(head) > 80 then
        done(base .. "\n**preview:** " .. vim.fn.strcharpart(head, 0, 79) .. "…")
      else
        done(base .. "\n**preview:** " .. head)
      end
    end,
  },
}
```
