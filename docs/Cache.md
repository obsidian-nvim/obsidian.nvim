---
title: "Cache"
tags:
  - configuration
  - performance
---

The cache is disabled by default. To use it, enable it in your `obsidian.nvim` config:

```lua
require("obsidian").setup {
  cache = {
    enabled = true,
  },
}
```

The default backend is `json`. It writes a cache file under Neovim's cache directory and reuses it between sessions. You do not need to set `backend = "json"` unless you want to be explicit.

The metadata cache supplies the shared reference index used by `:Obsidian quick_switch`, `:Obsidian attachments`, and ordinary reference completion (`[[query`). It also accelerates vault-wide heading completion (`[[##query`). You do not need to enable it to complete attachments or find unresolved links.

## What Gets Cached

The cache stores typed note and attachment entries that help `quick_switch` build picker entries:

- note/file path
- note ID and aliases
- headings (original text, normalized anchor, level, and line)
- tags
- frontmatter properties
- outgoing links
- tasks
- file modification time and size
- attachment extension and file statistics

Attachment content is not stored in the metadata cache.

The cache is derived data. You can delete it at any time; `obsidian.nvim` will rebuild it on the next startup or file change.

## Volatile indexes

Some derived data is intentionally kept in memory and is never written to the
configured backend. These values are built only when the corresponding feature
is first used:

- vault-wide block candidates
- source-aware tag occurrences and completion counts
- the reference index: note identifiers, attachment paths, unresolved targets and their source locations
- per-buffer parsed documents and inlay-hint responses
- note-name and alias lookup symbols used by link suggestions

Vault indexes react to normalized create, change, delete, and rename events.
The editor applies unsaved changes at query time, without changing these disk indexes.
Per-buffer values use the buffer's changed tick and are removed when the buffer
is detached. Workspace and relevant configuration changes invalidate these
values automatically.

The `memory` backend is different: it is an in-memory implementation of the
persistent metadata store and still performs that store's startup scan.
Volatile indexes do not perform work at startup and cannot be replaced with a
custom backend.

## Unsaved notes

Navigation, completion, and vault queries such as backlinks and tags see unsaved edits in named note buffers, even when hidden or not yet written. This works with the cache on or off.

External grep pickers, `:Obsidian check`, sync, and the Obsidian app see saved files only. Unsaved text never goes into the JSON cache.

## Quick Switch Options

By default quick switch only shows existing notes. To include unresolved links and attachments:

```lua
require("obsidian").setup {
  quick_switch = {
    show_existing_only = false,
    show_attachments = true,
  },
}
```

`show_attachments = true` adds existing attachments. Independently, `show_existing_only = false` adds unresolved links to both notes and attachments. Selecting a missing attachment lets you supply the file; selecting a missing note lets you inspect its references or create the note.

### First use and later updates

Without cached metadata, the index discovers paths with ripgrep or the filesystem walker. Listing existing files doesn't require parsing their contents. The reference index excludes hidden files, the vault configuration directory, `.gitignore` matches and `file.ignore_filters` matches.

Finding unresolved links requires knowing both what exists and what other notes link to. The first quick switch requesting those links waits for the complete index. Without metadata this reads notes in small batches and can take noticeably longer than subsequent opens. [[Completion]] can warm the same index in the background without delaying its first response for the full scan.

After that, edits replace the affected rows and update dependent references. Prepared picker entries and completion links are reused in memory. Neither picker entries nor LSP responses are written to the metadata store.

## Enable the Cache

You can also set the backend explicitly:

```lua
require("obsidian").setup {
  cache = {
    enabled = true,
    backend = "memory",
  },
}
```

## Cache Location

With the default `json` backend, the cache file is stored at:

```text
{stdpath("cache")}/obsidian.nvim/{sha256(vault_path):sub(1, 16)}/index.json
```

Each vault gets its own cache directory. This leaves room for optional derived
artifacts without putting large content in `index.json`.

## How Updates Work

On startup, `obsidian.nvim` checks the vault for supported Markdown files and attachment types and updates entries whose modification time (including nanoseconds) or size changed.
Persisted entries are not exposed to queries until this validation finishes.

The JSON backend uses a versioned schema. Incompatible cache data is discarded
and rebuilt from the vault rather than migrated in place.

LSP `textDocument/didSave` notifications refresh saved notes immediately. Plugin-initiated moves, renames, and deletes update the cache directly, while file watch events cover external changes.

The cache follows your existing `file.ignore_filters` setting. Vault
configuration files and Git internals are excluded.

To force a full rescan after external changes or suspected stale data, run:

```vim
:Obsidian rebuild_cache
```

The command reparses every supported note, removes entries for missing files, and flushes the rebuilt cache immediately.

## Backends

Built-in backends:

- `json`: default, persists between sessions
- `memory`: in-memory only, useful for tests or temporary sessions

Custom backends can be registered before setup:

```lua
require("obsidian.cache").register("my-store", {
  open = function(opts)
    return store
  end,
})

cache = {
  enabled = true,
  backend = "my-store",
}
```

A store implements `get(key)`, `all()`, `put(key, row)`, and `delete(key)`. `flush()` and `close()` are optional.

## Limitations

- The cache currently powers `:Obsidian quick_switch`, `:Obsidian attachments`, ordinary note-reference completion, and vault-wide heading completion.
- Heading and block completion remain query-filtered instead of sending every heading or block to the completion engine.
- Running several Neovim instances on the same vault can cause cache updates to race.

## See also

[[Completion]] · [[Search]] · [[Workspace]]
