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

`opts.resolvers.date` is used by daily-note picking APIs, including `:Obsidian dailies` through `daily.pick()`.

```lua
---@class obsidian.resolver.DateCtx
---@field intent string
---@field cadence string|?
---@field offset_start integer|?
---@field offset_end integer|?
---@field default_timestamp integer|?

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

## Inline completion resolver

`opts.resolvers.inline_completion` builds inline completion items for text being typed. Replacing it overrides the built-in plain-text and wiki-link suggestions derived from cached note names and aliases.

```lua
---@class obsidian.resolver.InlineCompletionCtx
---@field bufnr integer
---@field note obsidian.Note
---@field position lsp.Position
---@field context lsp.InlineCompletionContext

---@alias obsidian.resolver.InlineCompletionResult lsp.InlineCompletionItem[]|lsp.InlineCompletionList
```

The returned items must be valid, serializable LSP inline completion items.
