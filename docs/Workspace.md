---
title: "Workspace"
tags:
  - configuration
  - vaults
---

## Vault-based workspaces

For most Obsidian users, each workspace you configure in your obsidian.nvim config should correspond to a unique Obsidian vault, in which case the `path` of each workspace should be set to the corresponding vault root path.

For example, suppose you have an Obsidian vault at `~/vaults/personal`, then the `workspaces` field in your config would look like this:

```lua
config = {
   workspaces = {
      {
         name = "personal",
         path = "~/vaults/personal",
      },
   },
}
```

However obsidian.nvim's concept of workspaces is a little more general than that of vaults, since it's also valid to configure a workspace that doesn't correspond to a vault, or to configure multiple workspaces for a single vault. The latter case can be useful if you want to segment a single vault into multiple directories with different settings applied to each directory. For example:

```lua
config = {
   workspaces = {
      {
         name = "project-1",
         path = "~/vaults/personal/project-1",
         -- `strict=true` here tells obsidian to use the `path` as the workspace/vault root,
         -- even though the actual Obsidian vault root may be `~/vaults/personal/`.
         strict = true,
         overrides = {
            -- ...
         },
      },
      {
         name = "project-2",
         path = "~/vaults/personal/project-2",
         strict = true,
         overrides = {
            -- ...
         },
      },
   },
}
```

## Selecting a workspace

`:Obsidian workspace NAME` selects the workspace used by `:Obsidian quick_switch`, `:Obsidian search`, and daily notes. You can search another vault without leaving the open note. Closing a picker and returning to that note keeps your selection. Entering a different note selects its workspace automatically.

Actions on a note, such as inserting a link, merging, or moving it, use the workspace that owns the note. In Lua, `Workspace.dir()` returns the selected root; `Workspace.dir(source_path)` resolves the source’s root, falling back to the selection if the path has no workspace.

## Choosing a workspace path at setup

A workspace can be any existing directory; it doesn't need a `.obsidian/` folder. For example, if you keep project notes in `~/project/docs`, configure that directory as a workspace. Opening a Markdown file outside all configured workspace roots does not attach obsidian.nvim to it or make its parent a workspace.

If the directory isn't known when you write your config, `path` can be a function. obsidian.nvim calls it once during `setup()`, not when you enter a buffer or change directories. This example uses the working directory at setup as the workspace root:

```lua
require("obsidian").setup {
   workspaces = {
      { name = "project", path = vim.fn.getcwd, strict = true },
   },
}
```

A path function may return `nil` to skip that workspace. At least one configured workspace must resolve to an existing directory.

## See also

[[File]] · [[Daily-Notes]] · [[Note]]
