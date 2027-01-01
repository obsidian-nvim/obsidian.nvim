# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html) with respect to the public API, which currently includes the installation steps, dependencies, configuration, key mappings, commands, and other plugin functionality.

## Unreleased

### Added

- Construct Obsidian URIs and check locally supported actions from Lua without setting up the plugin.
- `:Obsidian attachments [QUERY]` lists existing attachments in the selected vault and opens selections with `vim.ui.open`.
- `Note.get(src, opts)` reads a note by buffer number (`0` for current) or exact path, preferring loaded text without opening a buffer.
- Set `file.watch = false` to disable recursive file watching globally or per workspace.
- Raise minimum supported neovim version to `0.12.2`.
- `resolvers.note_preview` for customizing the preview/documentation lines of LSP completion items, resolved lazily per item via `completionItem/resolve`; the default rendering shows a `**title:**` line (frontmatter `title` or first H1) (#966).
- Follow `obsidian://` Markdown links and autolinks inside Neovim through link navigation. Supports `open`, `new`, `daily`, `unique`, `search`, and `choose-vault`, including heading/block targets, section content insertion, and tab/split opening. File-modifying links require confirmation by default; URI targets stay inside configured workspaces. See [Navigation](docs/Navigation.md#obsidian-uri-links).
- Shared note APIs for whole-body and descendant-section insertion, explicit spacing modes, case-insensitive heading selection, exact-path creation, and noninteractive filename validation. URI actions reuse these APIs rather than maintaining a separate editing implementation.
- JXL/JPEG XL Support.
- Opt-in [Org-style outline folding](docs/Folding.md#org-style-fold-cycling) for Markdown headings and YAML frontmatter, with local subtree cycling and whole-note Overview, Contents, and Show all views.
- Link and checkbox editing actions now work with `:h multicursor`.
- [Link completion](docs/Completion.md#link-targets) now suggests attachments and unresolved targets. Missing links show the same source references as Quick Switch.

### Fixed

- Parse dates before 1970 on Windows, including `69` as 1969.
- Parse two-digit `YY` and `GG` years using Moment.js's fixed 1969–2068 range, regardless of the current year.
- Footnote references and renames no longer mistake `[[^id]]` wiki links for footnotes. Slides ignore footnote markers in code and comments.
- Following a footnote now treats its ID literally and warns about duplicate definitions instead of jumping to the first one.
- Count words and characters in the buffer the footer belongs to, even after switching notes.
- Refresh tag and block indexes when saving a note in Neovim with `file.watch = false`.
- Refresh references and missing-link locations after plugin note writes, renames, moves, merges and deletes and LSP file or folder renames without waiting for filesystem watchers.
- Update links when moving a note with `move_note`, respecting `link.auto_update` and preserving unsaved drafts (#1091).
- Keep explicit workspace selection for vault-wide commands while note-local operations use the workspace owning the note, allowing Quick Switch and Search to target another vault without first leaving the current note (#1061).
- Use the active workspace for both daily note paths and settings after `:Obsidian workspace`.
- Avoid argument-limit and stack-overflow failures when searching properties across large vaults with caching disabled.

- Display attachment filenames rather than size suffixes for wiki image embeds such as `![[image.jpg|100]]`.
- Substitute multiple unknown template variables on one line independently and allow escaped literal braces (`\{{` and `\}}`).
- Preserve the first line and full line length in linewise visual mode (`V`) selections such as `extract_note` and handle empty lines safely.
- Write note content without Windows text-mode newline conversion, preventing stray carriage returns in open buffers after saving.
- Propagate file write and buffered-close failures so failed note saves keep source buffers modified and atomic writes do not replace destinations.
- Preserve percent-encoded query values when following URI links instead of decoding query delimiters before dispatch.
- LSP rename (`vim.lsp.buf.rename()`) renames block ids, headings (ATX and setext, with the links naming them), footnotes, tags (inline and in the frontmatter, with their subtags; renaming onto an existing tag merges them) and attachments (the file and every reference) under the cursor.
- Escape the alias pipe (`[[Note\|alias]]`) when a link is inserted into a table row, so the link no longer splits the cell.
- telescope.nvim file selection actions for Obsidian entries.
- Resolve lazy-loaded and non-standard-path picker plugins by falling back to `require()` when the plugin directory is not yet on `runtimepath`.
- Detect loadable pickers in `:checkhealth obsidian` by requiring their modules; this may trigger lazy loading.
- Preserve Unicode and punctuation in YAML frontmatter keys when saving notes (#1051).
- Fix picker previews for binary attachments containing NUL bytes.
- Typo in `WorkspaceSet` auto evant name.
- Resolve note embeds asynchronously, so saving a note no longer blocks while embedded notes are looked up (#1069).

### Changed

- `[[note#heading` completion reads headings from the [cache](docs/Cache.md) when it is ready, and then only offers notes whose name, ID or alias matches.
- Initial cache indexing and `:Obsidian rebuild_cache` run in batches with native progress. Rebuilds keep the previous index available until the scan finishes. Lua callers of `cache.notes.reindex()` should use `cache.notes.reindex_async(on_done)` and read the rebuilt index in `on_done`.
- `:Obsidian check` scans notes at any depth in batches with native Neovim progress and includes parser errors in its summary. Removed cosmetic LSP initialization progress messages.
- Workspace state and resolution now live in `require("obsidian.workspace")`: use `current()`, `list()`, `set()`, `find()`, `dir()`, and `options()`; legacy `Obsidian.workspace`, `Obsidian.workspaces`, `Obsidian.dir`, and `Obsidian.buf_dir` state is read-only, and workspace path functions are evaluated once during setup.
- Note detection uses lowercase `.md`, `.markdown`, `.qmd`, and `.base`; attachment extensions remain case-insensitive. `api.path_is_note` remains an alias for `require("obsidian.filetypes").is_note`.
- Obsidian's UI no longer automatically disables itself when `render-markdown.nvim` or `markview.nvim` is detected. Set `ui.enabled = false` when using another renderer; `ui.enable` remains supported for compatibility.
- Semantic note searches, navigation, and completion see unsaved changes in named buffers, including new notes. Rename no longer runs `:wall` to discover references. `link_new` and `extract_note` leave the source buffer unsaved.
- Quick Switch and link completion share an in-memory reference index. Quick Switch can include attachments and unresolved links without the metadata cache and skips missing-link lookup in existing-only mode.
- LSP command dispatch exposes only commands used by built-in code actions, completion, and inlay hints, plus registered custom handlers. Lua actions remain callable directly from Lua.
- LSP rename on plain text and other elements no longer renames the current note; `prepareRename` answers "Nothing to rename". Use `:Obsidian rename` to rename the note of the current buffer.
- `:Obsidian rename [NEWNAME]` renames the note of the current buffer directly, wherever the cursor is, instead of going through LSP.

## [v3.16.10](https://github.com/obsidian-nvim/obsidian.nvim/releases/tag/v3.16.10) - 2026-10-28

### Added

- Inline Markdown note embeds with Tree-sitter highlighting, live refresh, full heading and block transclusion, paged whole-note previews, and `<C-a>` / `<C-x>` navigation.
- `require("obsidian.link")` exposes `replace`, `insert`, and `unlink` for replacing ranges, inserting link text at a position, and removing link markup; link actions and suggestions use these operations.
- `:Obsidian properties [KEY] [VALUE]`, a three-stage picker over frontmatter properties (keys, then values, then matching notes), mirroring `:Obsidian tags`.
- `search.find_blocks_async()` for finding existing and unlabeled block-reference candidates.
- Code action `link_suggestions` ("List unlinked outgoing mentions") - select an unlinked target note, then select locations in the current buffer to convert them to links. Scanning skips existing links, code blocks, inline code, frontmatter, tags, and URLs. Requires cache.
- Code action `backlink_suggestions` ("List unlinked incoming mentions") - find unlinked plain-text mentions of the current note (by title or alias) across the vault and convert them to links. Requires cache.

### Changed

- Don't inject inlay hints when an completion is active.
- Cache inlay hints in memory for performance.
- Build vault-wide block and tag indexes lazily in memory, update them after file changes, and share buffer-aware cache lifecycle handling across parsed documents, inlay hints, and link-suggestion symbols.
- Actions `link` and `link_new` actions now run in normal mode, using current word or link suggestions under the cursor.

### Fixed

- Keep reserved frontmatter fields synchronized between note attributes, metadata, and cached notes.
- Note navigation when note is resolved, but failed to resolve section suffixes like `#heaing` and `#^block_id` will not prompt to create note.
- Following a block link such as `[[note#^id]]` to a list item now lands on that item instead of the first item of the whole list. Block IDs in lists, quotes, and tables now resolve to the same boundaries as block completion.
- `:Obsidian paste_img` reports a missing clipboard tool (such as `pngpaste`) instead of saying the clipboard has no image.

## [v3.16.9](https://github.com/obsidian-nvim/obsidian.nvim/releases/tag/v3.16.9) - 2026-10-13

### Added

- Support CommonMark autolink navigation (#951).
- Use quartz to build a documentation site.

### Fixed

- YAML parsing now preserves sibling fields in arrays of frontmatter objects.
- Sync setup now prompts for the end-to-end encryption password when linking an existing encrypted vault (#984).
- Note saves preserve unsaved changes from an open buffer.
- Deprecated `mappings` configuration is removed during normalization.
- Properly merge note not incorporating the original source note (#982).

## [v3.16.8](https://github.com/obsidian-nvim/obsidian.nvim/releases/tag/v3.16.8) - 2026-09-28

### Added

- LSP `documentLink` capability for `gx` to work on links.
- `unlink` code action to replace a link with its display text, falling back to the target note path stem.
- `:Obsidian quick_switch` new capabilities:
  - `opts.quick_switch.show_existing_only` default to `true`.
  - `opts.quick_switch.show_attachments` default to `false`.
- Prompt to confirm deletion for notes that have backlinks and attachments.
- Attachment destination and vault-wide reference resolution, with `attachment.rename()` and `attachment.delete()` APIs.
- Line-level Markdown list item and task parsers (`obsidian.parse.line.list_items`, `obsidian.parse.line.tasks`) with unified marker, indentation, and task-state metadata.
- Edits to frontmatter upon editing notes are now merged with said edits in the undo tree. Now you only need to press undo once to revert said note changes instead of twice to revert the frontmattter change as well.
- Dedicated date, URI, link-location, and Markdown heading APIs.

### Changed

- Note-reference completion uses cached metadata when available and delegates fuzzy filtering to the completion engine (#962).
- Checkbox detection and conceal now follow CommonMark/GFM list syntax (e.g. `-- [ ]` and `++ [ ]` are no longer treated as checkboxes) and support multi-byte checkbox states.
- YAML Parser will emit ranges for internal use.
- Link targets are decomposed once into location, anchor, and block components instead of using `obsidian.util` suffix helpers.
- `obsidian.util` now contains only shared string, filename, callback, deprecation, and file-writing helpers.
- The documented minimum Neovim version is now 0.11, matching runtime checks and CI.
- Unified internal document parser for ignored ranges.
- Unified tag module for tag related operations.
- `]o`/`[o`/`actions.nav_link` will jump to link suggestions when cache is enabled.

### Fixed

- Links in frontmatter can be followed, concealed, and discovered as backlinks (#979).
- Rename no longer inserts frontmatter when `frontmatter.enabled = false`.
- Footer backlink refreshes are no longer triggered by file events that cannot change them (attachments, hidden files such as formatter temp files like `.conform.*.md`), removing a source of vault-wide scans racing with writes (#967).

## [v3.16.7](https://github.com/obsidian-nvim/obsidian.nvim/releases/tag/v3.16.7) - 2026-09-01

### Added

- Use `ImageMagick` when installed to fix macos `pngpaste` contrast issue #931.
- Obsidian-style vault-wide heading completion with `[[##query`, using cached heading metadata when available and filesystem search otherwise (#320, #505, #749).
- Setup-time configuration validation with aggregated errors and `:checkhealth` reporting (#79).
- Runtime enum tables for configuration values and type check, exported through `require("obsidian.types")`.
- `daily_notes.start_of_week` for configuring Moment-style week formats.
- Obsidian-style block completion with previews and automatic IDs for unlabeled blocks, using `[[^query`, `[[note^query`, `[[note#^query`, or `[[^^query` (#505, #749).
- Added separate icons module to support obsidian related filetypes and usecases.
- Fallback libuv-based fs walker that makes `ripgrep` optional in file finding.
- Fallback interactive UI for `picker.select`.
- `require"obsidian.picker.PICKER_NAME".setup()` to add `obsidian_files` and `obsidian_grep` sources for pickers.
- Experimental Inlay Hints support when cache is enabled, suggesting potential links, use `smart_action` to accept.
- Multi-workspace aware note resolution: `api.find_workspace` now matches the most specific workspace for any path (including non-note and non-existent paths).
- Optional `source_path` for note creation, resolving workspace-specific config (`note_id_func`, `note_path_func`, `notes_subdir`, `new_notes_location`) and the `current_dir` strategy.
- Optional `dir` argument on `daily_note_path`, `new_unique_id`, and `new_unique_note` to resolve against a specific workspace/folder.
- Optional `bufnr` and `position` arguments on `api.cursor_link` / `api.cursor_tag`.
- `Note.rename` for scripting note renames.
- Invalid filenames are checked on `Note.create` and `Note.rename`.
- Bookmark management support for adding the current note, heading, block, or URL, bookmarking note picker selections, removing bookmarks, and moving bookmarks into groups.
- `:Obsidian rebuild_cache` command to force cache rebuild.

### Fixed

- Footer backlink counts now refresh on watched-file changes instead of running a vault-wide search every 10 seconds per buffer (#939).
- Named-note heading completion now preserves the heading's original case and spelling in wiki links.
- No `Note.create` interrupt calls in completion.
- `:Obsidian sync log` opens real obsidian-headless cli logs.
- YAML frontmatter dumping now quotes ambiguous string values and safely handles backslashes and single quotes.
- Link-suggestion inlay hints exclude templates and refresh immediately after acceptance.
- Absolute `templates.folder` paths resolve outside the vault without creating nested directories inside it (#761).
- `ripgrep` tag search will work for `fileformat=dos`.
- Fzf-lua builtin previews work with the fzf-tmux profile.
- Fzf-lua picker selections now honor multi-select consistently across files, grep, and list pickers.
- Picker will apply `format_item` consistently.
- Cache will be triggered by buffer writes.
- Fixed `attempt to index local 'pos' (a nil value)` error in `:Obsidian toc` by dropping redundant `pos` passing to `vim.lsp.buf.document_symbol`.
- `api.path_is_note` now checks proper path containment instead of substring matching.
- `api.templates_dir` resolves against the given workspace root.
- Search and backlink lookup now resolve the workspace from the searched/note path, and `find_async` applies that workspace's `file.ignore_filters`.
- `Workspace.set` keeps the single-vault cache aligned when switching workspaces.
- LSP note rename updates only link destinations, preserving aliases like `[[index|index]]`.
- LSP folder rename updates vault-relative links without changing stem-only links.
- Note rename duplicate-name warning only blocks same-folder filename collisions.

### Changed

- Vault-wide block completion reuses an in-memory candidate index, updates only affected notes after watched-file changes, coalesces overlapping requests, and honors `completion.min_chars`.
- **Breaking:** `find_files`, `find_notes`, `grep`, and `grep_notes` callbacks now receive a list of selected results. Multiple results use the quickfix list by default.
- Deprecate old `picker.pick`, internally use `picker.select` with better multi-select and preview_item support.

## [v3.16.6](https://github.com/obsidian-nvim/obsidian.nvim/releases/tag/v3.16.6) - 2026-07-25

### Added

- Added code action `insert_link`, `insert_tag`, `add_tag`.
- Added `actions.search_tags` that powers `:Obsidian tags`.
- Basic cache system, see `:Obsidian help Cache`
- `:Obsidian quick_switch` now works with aliases.
- `opts.resolvers` to allow better way to add/pick dates/attachment and other future primitives.
- Dedicated line tag parser.
- Added code action `toggle_recording` to add recordings to your vault as attachment, see `:Obsidian help Audio-recorder`

### Fixed

- Properly normalize cached paths.
- `api.open_note` off by 1 jumping.
- Github work flows will use `emmylua_check`.
- Picker integration will resolve when first invoked, to avoid lazy loading issues.
- Cache based quick_switch will match case insensitively.
- Guard against checking frontmatter tags when no frontmatter exists.

## [v3.16.5](https://github.com/obsidian-nvim/obsidian.nvim/releases/tag/v3.16.5) - 2026-06-25

### Added

- Added `opts.callbacks.create_note` and `ObsidianNoteCreate` event to run action after note creation, see `:Obsidian help Note`.
- LSP folding support, see `:Obsidian help Folding`.
- Sync supports creating remote with end to end encryption password.
- Navigating to an anchor or block link now briefly highlights the full referenced section, like the Obsidian app. The highlight group is `ObsidianBlink` (defaults to `Visual`) and the duration is controlled by `vim.g.obsidian_blink_duration` (ms, defaults to 500).
- `note.sections` and the `obsidian.Section` type: header anchors and blocks now carry the full section/paragraph range (`anchor.section`, `block.section`). Anchors are also collected for setext (`===`/`---` underline) headings now.
- `obsidian.Range`, a minimal shim of the experimental `vim.range()` API (0-based, end-exclusive) used by `obsidian.Section`.
- LSP document symbols now report real section ranges instead of zero-width ranges.
- Add `opts.file.ignore_filters` to exclude directories completely from the plug-in.
- Sync supports switching backend and one shot sync on file write
  - `opts.sync.backend` -> `obsidian` / `git` (WIP)
  - `opts.sync.trigger` -> `continuous` / `on_write` / `manual`
  - `vim.g.obsidian_sync_on_write_debounce_ms` for `on_write` defaults to 2000 (experimental value, override in `post_setup` callback)
- References/Backlinks will find unresolved links.
- LSP filewatch capability for internal use in sync and cache.
- Footnote support, mirroring the Obsidian app:
  - goto-definition on `[^1]` jumps to the `[^1]:` definition, and back to the first reference from the definition; unresolved footnotes prompt for content and insert a definition.
  - references finds all occurrences of the same footnote in the current note.
  - completion of existing footnotes after typing `[^`, plus a create item for unresolved ids that prompts for content and inserts the definition (`obsidian.footnote_new`).
  - `:Obsidian footnotes` to view footnotes of the current note via `vim.ui.select` with preview.

### Fixed

- LSP references on block ids and block links will work properly.
- `frontmatter.enabled = false` now prevents `:Obsidian new` from writing the default frontmatter template. Closes #862.
- Proper trigger characters for neovim native LSP completion to work.
- After `actions.move_note`, buffers can be properly saved without warning.
- Sync will properly log cli errors.
- YAML will not force quoted number strings into number.
- Warns if workspace folder does not exist.
- Picker will properly require available picker in runtime path, and fallback to native.
- Bring back the ordinal fallback to the display and filename in the telescope picker.
- `[[` completion no longer lists the "(create)" item above an existing note match; existing-note results now always sort before create-new-note items, regardless of which completion source resolves first.

### Changed

- Raise minimum supported version to `0.11`.
- `new_notes_location` when `current_dir` but the current buffer is not valid note file, fallback to current working directory.

## [v3.16.4](https://github.com/obsidian-nvim/obsidian.nvim/releases/tag/v3.16.4) - 2026-06-03

### Added

- Update link in buffer when creating a new note via `follow_link`.
- Minimal `.base` support, definition, references and quick_switch will work.
- Proper resolve `.base` file only with explicit suffix.
- `:Obsidian bookmarks` to view existing bookmarks.
- use `vim.g.obsidian_default_keymap` to disable the default keymaps.
- `attachment.add(src, opts)` and `actions.add_attachment(src, opts)` for adding:
  - filepath and urls for attachment
  - folders will open a file picker
  - see docs at <https://obsidian-nvim.github.io/obsidian.nvim/Attachment>
- `Note` class can carry a `template` field.
- LSP completion replaces completion plugin based completion.
- Frontmatter tag completion.
- Unicode/CJK tag support across parsing, completion, and UI highlighting (e.g. `#café`, `#中文`).
- Sync supports End-to-end encryption password.

### Changed

- Always call async version of search functions internally, blocking version are just for scripting.

### Removed

- `should_write` option on `Note.create` is removed. Call `note:write {}` explicitly instead.

### Fixed

- `Note.save` no longer raises `E94: No matching buffer` when the save path contains Vim regex-special characters (e.g. `[`, `]`, `*`). The `:checktime` call now passes a bufnr instead of the path string.
- Preserve anchors and blocks when creating notes from unresolved links.
- WIP: proper async jobs and no `block_on` calls which performs bad on windows.
- snacks picker now honors `picker.note_mappings.new` (and any other query mappings) for `find_files`, `grep` and `pick`, so creating a new note from the typed query (e.g. `<C-x>`) works on par with the telescope/fzf integrations.
- Respect `frontmatter.sort` for notes that already have frontmatter (the parsed key order was silently overwriting the configured sort). Closes #818.
- Skip empty list items in `tags`/`aliases` frontmatter validators so template placeholders no longer surface as `vim.NIL` validation errors. Refs #801.
- Preserve template frontmatter when `frontmatter.enabled = false` (the strip+merge round-trip previously dropped it because `update_frontmatter` short-circuits). Closes #801.
- Sync by default syncs core plugin settings and data for bookmarks and future compatibility support.

## [v3.16.3](https://github.com/obsidian-nvim/obsidian.nvim/releases/tag/v3.16.3) - 2026-05-08

### Added

- Add unique note creation prompt option for missing definitions.
- LSP client commands can run actions in actions.lua.
- Add `Note.insert_text` for inserting text under a specific section
- Support `workspace/symbol` to search through note, note aliases and headings.
- `actions.move_note` to move current note to a folder in the current workspace.
- Add `padding_top` option to `Note.insert_text` for configuring blank lines inserted at the top of notes.
- `:Obsidian help` has cmdline completion for wiki pages.
- Obsidian sync client will emit `ObsidianSyncChanged` autocmd event for better status rendering.
- Support LSP code_action:
  - Add code_actions with `require"obsidian".code_action.add`.
  - Delete code_actions with `require"obsidian".code_action.del`.
- `Note.create` accept a `title` field for readable name for note.
- Refactor `Note.insert_text` with flattened and flexible opts for more-expressive configs

### Fixed

- YAML parser handling of null values and dashes.
- Uses byte offsets consistently in completion sources.
- Fix `Note.insert_text` to add blank-line when inserting at top of note even when it is empty.
- Switch workspace will not produce failed to pause sync log for not configured workspace.
- Set `opts.sync.configs = {}` to disable obsidian.nvim from racing to sync config with obsidian app using the same folder.
- Removes unnecessary sync log messages.
- Unique note creation through link gets a proper readable title instead of id.
- Updated picker enum values to use correct module names and added picker configuration documentation in README.md.

## [v3.16.2](https://github.com/obsidian-nvim/obsidian.nvim/releases/tag/v3.16.2) - 2026-04-08

### Added

- Custom `includeexpr` to allow goto file actions, like `:h gf`, `:h CTRL-W_f` and `:h CTRL-W_gf`
- Support `obsidian-headless` sync client.
- `:Obsidian sync` for a menu to manage sync state.

### Fixed

- Command completion no longer appear for commands that are disabled through `module.enabled`.
- Definition will properly filter on matched anchors and blocks.
- Do not throw an error when blink.cmp's per_filetype config for markdown is not a list.

## [v3.16.1](https://github.com/obsidian-nvim/obsidian.nvim/releases/tag/v3.16.1) - 2026-04-05

### Added

- `search.sort_by` can now be set to `false` to disable sorting of search results.
- Support `workspace/didRenameFiles` and file changes will be prompted with confirmation to rename references.
  - Use `opts.link.auto_update` to control whether ask for confirmation or auto run, false by default.
- `make docgen` to auto update module docs with up to date module options.

### Fixed

- Apply configured `note.template` in `extract_note` action, matching the behavior of the `new` action.
- Help wiki workspace is set to `strict` to avoid being misidentified for other markdown files.
- Prevent crash when dumping nested empty arrays.
- Mapping `q` to be quit in normal mode in snacks picker.
- Wrong migration process for `opts.use_advanced_uri`.
- Tag finding will not generate false positives of other list fields.
- `toggle_checkbox` now works on blank/whitespace-only lines when `checkbox.create_new` is enabled.
- Proper `filter_text` so that nvim-cmp's matcher don't rule out completion items.
- Properly disambiguate completion items with same stem.
- Decoupled `checkbox` and `template` enabled field check in commands.

## [v3.16.0](https://github.com/obsidian-nvim/obsidian.nvim/releases/tag/v3.16.0) - 2026-03-16

### Added

- New `link` module options: `link.style`, `link.format`.
- `link.format` is fully obsidian app compatible, controlling how path is formatted
  - `shortest`: shortest file path when possible.
  - `relative`: relative path from the current note file.
  - `absolute`: vault-relative absolute path.
- New `unique_note` module compatible with [obsidian app's unique note creator](https://help.obsidian.md/plugins/unique-note)
  - `:Obsidian unique_note`
  - `actions.unique_link`
- Multiline strings in frontmatter with `|` syntax is properly preserved.
- `:Obsidian template` will merge frontmatter.
- `opts.checkbox.order` accept an `""` to change checkbox to list item.
- `obsidian-ls` acts more properly like LSP
  - handle libuv scheduled callbacks
  - send progress messages

### Changed

- Deprecated `preferred_link_style`, `wiki_link_func`, and `markdown_link_func` in favor of `link.style`.
- Returning nil or empty table in `opts.frontmatter.func` means no inserting frontmatter.

### Fixed

- `note.title` is now correctly transferred when creating a note from a template, so custom `frontmatter.func` functions receive the user-entered title.
- `:Obsidian tags` now respects `search.sort_by` and `search.sort_reversed` config options.
- Wiki links in frontmatter will be properly quoted.
- Numbers in `tags` and `aliases` will be preserved.
- `insert_tag` action will check for non-existing tag.

## [v3.15.11](https://github.com/obsidian-nvim/obsidian.nvim/releases/tag/v3.15.11) - 2026-03-05

### Added

- Built-in `title_id` note ID preset for UTF-8 slug IDs with collision suffixing.
- Date parser for common date formats.
- `:Obsidian today` can accept a specific date.

### Fixed

- `:Obsidian tags` support Unicode tags.
- `opts.checkbox.enabled` works.
- Telescope picker filtering works with right ordinal value.
- `api.resolve_attachment_path` will resolve file uri paths.

## [v3.15.10](https://github.com/obsidian-nvim/obsidian.nvim/releases/tag/v3.15.10) - 2026-02-18

### Added

- `:Obsidian tags` and `api.cursor_tag` will work for tags in frontmatter.

### Fixed

- Fixed markdown backlinks, so they are properly located with regex and respect to anchoring
- Template substitutions revert to support string values.
- Cmdline completion will work for multiple arguments.
- `:Obsidian open`'s argument completion will work.

## [v3.15.9](https://github.com/obsidian-nvim/obsidian.nvim/releases/tag/v3.15.9) - 2026-02-13

### Added

- Added support for moment.js style date format for:
  - `opts.templates.date_format`
  - `opts.templates.time_format`
  - `opts.daily_notes.date_format`
  - `opts.daily_notes.alias_format`
- `actions.start_presentation`.
- Support for template substitution suffix, like `{{date:YY}}`
- `actions.new`.

### Changed

- `:Obsidian new` will act like `new_from_template` and write new note to disk.

### Fixed

- Fixed checkbox toggle affecting incorrect lines when stale visual selection marks are present.
- Goto definition should not throw error if templates.folder is not set.
- Fixed completion insertion misaligned under CJK languages
- Fixed completion references source unable to fetch by rolling back the `find_workspace` function in `Path.vault_relative_path`
- Fixed custom `templates.substitutions` (and other nested config tables like
  `ui.checkboxes`) silently replacing defaults instead of merging with them.

## [v3.15.8](https://github.com/obsidian-nvim/obsidian.nvim/releases/tag/v3.15.8) - 2026-02-04

### Added

- Added `opts.daily_notes.enabled`.
- Added `opts.templates.enabled`.
- Experimental `make checklua` to use `emmylua_check` to type check.

### Changed

- `completion`'s create note action also use `opts.note.template`.
- `create_new_note` action also use `opts.note.template`.

### Fixed

- Snacks picker actions now respect `allow_multiple` picker option.
- Template customizations falls back to global configuration if not provided

## [v3.15.7](https://github.com/obsidian-nvim/obsidian.nvim/releases/tag/v3.15.7) - 2026-01-29

### Fixed

- Releases will properly trigger syncing `docs/` to Github wiki.

## [v3.15.6](https://github.com/obsidian-nvim/obsidian.nvim/releases/tag/v3.15.6) - 2026-01-29

### Added

- `actions.toggle_checkbox` can be mapped in visual mode.
- `actions.add_property` to add key values to frontmatter.
- A new `opts.note` config module.
- `opts.note.template` that allows controlling the default template used by `:Obsidian new`.

### Changed

- No longer throw frontmatter warnings with searches that loading notes.
- Regression of adding title back as a field in `Note` class.

### Fixed

- `:Obsidian new` and `:Obsidian new_from_template` will properly add input as alias.

## [v3.15.5](https://github.com/obsidian-nvim/obsidian.nvim/releases/tag/v3.15.5) - 2026-01-28

### Added

- Export footer content as a buffer local variable `vim.b.obsidian_status`.
- Open any `[](uri)`, prompt for schemes outside whitelist `opts.open.schemes`.

### Changed

- Bare urls, file urls, mailto urls will no longer work, always enclose them in markdown list like `[my email](mailto:example@gmail.com)`

### Fixed

- Snacks picker actions now return the correct format for `mappings.lua`.
- Custom deprecate function to avoid the case `vim.deprecate` being set to no-op and users don't get deprecation warnings.

## [v3.15.4](https://github.com/obsidian-nvim/obsidian.nvim/releases/tag/v3.15.4) - 2026-01-10

### Added

- Anchors will support all unicode symbols.

### Changed

- Mappable actions are moved to `actions.lua`.

### Changed

- Footer is attached by buffer, and never throws error.

### Fixed

- Snacks picker getting nil when picking list of strings.
- Incorrect ripgrep glob escaping that makes some files not found.
- Frontmatter entries are no longer deleted on save if the value is nil.

## [v3.15.3](https://github.com/obsidian-nvim/obsidian.nvim/releases/tag/v3.15.3) - 2026-01-03

### Fixed

- Properly deprecate old follow options without error.

## [v3.15.2](https://github.com/obsidian-nvim/obsidian.nvim/releases/tag/v3.15.2) - 2026-01-02

### Added

- `definition` will by default open any attachment of filetypes that obsidian app supports with default system open application.
- LSP rename now reports no-op/duplicate names.

### Fixed

- `Footer`'s backlink count will be updated more lazily, by a counter controlled by `vim.g.obsidian_footer_update_interval`. (temporary solution before we have a cache system)
- New note completion not getting correct label due to previous refactor.
- Dailies picker order reversed by previous refactor.

## [v3.15.1](https://github.com/obsidian-nvim/obsidian.nvim/releases/tag/v3.15.1) - 2025-12-31

### Added

- Completion will work for resolve workspace based on current buffer.
- Ability to read `gitignore` and ignore blobs in `:Obsidian check` and other incoming features.

### Changed

- `Note.save` will preserve eol status.

### Fixed

- Remove incorrect `Note.crete`'s `tilte` field usage.
- Remove duplicates in note with multiple tags in `:Obsidian tags`.
- Picker will highlight search results as best as the backend supports.
- `:Obsidian new` allows multiple word argument.
- `daily_notes` note creation will not be effected by global `note_id_func`.
- completion input with `rg` globs like `{` are escaped properly.

## [v3.15.0](https://github.com/obsidian-nvim/obsidian.nvim/releases/tag/v3.15.0) - 2025-12-25

### Added

- `:Obsidian help` and `:Obsidian helpgrep` to browse help docs.
- `Backlinks` will work for buffers outside of current workspace, but in a configured workspace.

### Fixed

- Completions bug introduced by supporting quarto.

## [v3.14.8](https://github.com/obsidian-nvim/obsidian.nvim/releases/tag/v3.14.8) - 2025-12-17

### Added

- A new confirm option to choose template when creating note from link.
- Minimal support for quarto.

### Changed

- Further refactored util module to keep it clean.
- `Note` class no longer carry `title` field.

### Fixed

- Frontmatter will not be updated on save if there's a yaml syntax error.
- Always decode link locations for goto definition so encoded header and block will work.
- `eol` status of existing notes will be preserved when running `Note.save`.

## [v3.14.7](https://github.com/obsidian-nvim/obsidian.nvim/releases/tag/v3.14.7) - 2025-12-07

### Added

### Changed

- `references` can find tag references.
- `references` will resolve and follow `[[#^block]]` and `[block](#^block)` links.
- `references` will resolve and follow `[[#header]]` and `[header](#header)` links.
- Refactor `save_clipboard_image` for x11/tty display server to use `run_job` instead of `os.execute`
- Refactor `paste_img` and `img_paste` functions to return and handle img type as a string instead of boolean
- Expand `paste_img` functionality to support the following formats for Linux systems:
  - image/jpeg
  - image/png
  - image/avif
  - image/webp
  - image/bmp
  - image/gif

### Fixed

- `fzf` template picker fix.
- relaxed the condition to trigger folds in `smart_action`.
- Fixed visual selection corrupting multibyte UTF-8 characters (Cyrillic, CJK, emoji, etc.) in commands like `:Obsidian link_new` and `:Obsidian extract_note`. The fix uses LSP TextEdit with proper UTF-8 byte offsets, enabling future code actions preview support.
- `rename` now correctly updates all backlinks across files (#476):
  - Fixed pattern matching for filenames with special characters (`.`, `-`, etc.)
  - Fixed handling of multiple links on the same line
  - Fixed renaming notes with non-ASCII characters (Cyrillic, CJK, etc.) corrupting links
  - Preserves `.md` suffix in markdown links, omits in wiki links
- `follow_link` no longer shows duplicate entries when multiple LSP clients return the same file.
- `link_new` and `extract_note` now auto-save the parent file so backlinks are immediately discoverable.
- LSP server's handlers will properly return boolean for other plugin to check if request is successful

## [v3.14.6](https://github.com/obsidian-nvim/obsidian.nvim/releases/tag/v3.14.6) - 2025-11-23

### Added

- `fzf` when pick files will give proper previews.
- Github workflow will run tests in multiple neovim versions to ensure compatibility.

### Fixed

- `definition` will properly follow encoded paths.
- `rename` bug due do neovim API version difference.
- Note refactor actions bug due do neovim API version difference.
- `fzf` properly handles all mappings.

## [v3.14.5](https://github.com/obsidian-nvim/obsidian.nvim/releases/tag/v3.14.5) - 2025-11-13

### Added

- `definition` will resolve and follow `[[#^block]]` and `[block](#^block)` links.
- `definition` will resolve and follow `[[#header]]` and `[header](#header)` links.
- A new `search` module to contain search related options.

### Changed

- Internally no longer use `abc` for building class.
- Added `link` `link_new` and `extract_note` in `api.lua`.
- `opts.search_max_links` -> `opts.search.max_links`.
- `opts.sort_by` -> `opts.search.sort_by`.
- `opts.sort_reversed` -> `opts.search.sort_reversed`.

### Fixed

- Reference creation in case the line has Unicode characters does the replacing correctly by depending on the character count instead of byte count.
- Backlinks will properly resolve header.
- Properly set server offset_encoding for blink.cmp to properly handle completion offsets.

## [v3.14.4](https://github.com/obsidian-nvim/obsidian.nvim/releases/tag/v3.14.4) - 2025-11-06

### Changed

- Rename and Backlinks no longer use id and aliases to identify notes, to stay consistent with obsidian app.
- `api.open_buffer(path, opts)` -> `api.open_note(quickfix_entry, open_strategy)`

### Fixed

- Rename will not error on different id and file basename.

### Added

- A default picker implementation, no longer require any picker plugin.
- Properly implement definition through LSP API.

## [v3.14.3](https://github.com/obsidian-nvim/obsidian.nvim/releases/tag/v3.14.3) - 2025-10-19

### Fixed

- Properly switch to workspace on setup based on cwd.
- Properly resolve path to de-duplicate when resolving notes.

## [v3.14.2](https://github.com/obsidian-nvim/obsidian.nvim/releases/tag/v3.14.2) - 2025-10-11

### Fixed

- Fixed link and quick_switch commands by replacing deprecated `resolve_note_async` with picker interface.
- Added query parameter support to `picker.find_notes` method.
- Added query parameter support to snacks, telescope and fzf pickers.
- Improved search command building with `ignore_case` option.
- `follow_link` will properly follow file url.
- `follow_link` will properly follow url.
- `follow_link` will properly follow links base on location type.

## [v3.14.1](https://github.com/obsidian-nvim/obsidian.nvim/releases/tag/v3.14.1) - 2025-10-07

### Fixed

- `follow_link` properly prompt to create new note.

## [v3.14.0](https://github.com/obsidian-nvim/obsidian.nvim/releases/tag/v3.14.0) - 2025-10-07

### Added

- `Note:link` and `Note:backlinks` as convenience method.
- LSP `references` and `definition`.
- LSP `documentSymbol` -> `Obsidian toc`.
- Uses `selene` and `typos-cli` to check code quality.
- Add `opts.frontmatter.sort` to sort properties.
- `footer` and `Note.status` now show visual mode word/char counts.

### Changed

- `require"obsidian".module` now can be LSP completed for better api usage.
- remove custom enumerate function to use vim.iter.
- `blink` is checked before `nvim_cmp`.
- `opts.note_frontmatter_func` defaults to `require"builtin".frontmatter`.
- `Client.find_tags` -> `search.find_tags`.
- all commands and callbacks now don't have client as callback.
- Workspace module only export one method `set`.
- `config` is now its own module.
- `smart_action` now properly falls back to `<CR>` unless `Obsidian.opts.checkbox.create_new`.
- `rename` reimplemented with backlinks.
- Removed unused path methods.
- `opts.note_frontmatter_func` moved to `opts.frontmatter.func`.
- `opts.disable_frontmatter` moved to `opts.frontmatter.enabled`.
- `api.format_link` moved to `Note:format_link`.

### Fixed

- Use the default layout for `Snack.picker` to handle all configurations
- Replace non existing function `get_workspace_for_dir` with `find_workspace`
- Fixed async with minimal functions copied from `vim._async`.
- No longer notify user `Updated Frontmatter`.
- `Snacks.picker` now follow `sort_by` and `sort_reversed` settings.
- `Note.open` refactor, so that API works as expected.
- Cache note as buffer-local variable, to avoid loss of info.
- Fix duplicate frontmatter.
- Fixed case sensitive front matter tags query.
- Refactor tags command duplicate queries.
- Make sure fold options are remove on `BufLeave`
- Unified picker interface.
- `follow_link` will prompt to create on markdown paths that don't exist.
- remove any fold option overriding, only do fold when fold is setup by the user.
- support `[](./path)` pattern when finding backlinks.
- Remove tag false positives that are not on word boundary.
- Allow nil return in dynamic workspace paths.
- Fix typo in `open` command.
- Check if a user specified workspace exists before listing it as valid.
- Tags in html comments will be properly ignored.
- Allow for parent (`()`) and `/` char in frontmatter keys.
- Checkbox can be toggled in block quotes and create new works on blank line.
- Backlinks will find vault relative path without `.md` extension.
- Notes with same filename in different folders will be resolved by user picking.

## [v3.13.1](https://github.com/obsidian-nvim/obsidian.nvim/releases/tag/v3.13.1) - 2025-08-01

### Fixed

- Fixed incorrect call signature for `options.callbacks.post_set_workspace`
- Fixed incorrect fallback for `resolve_note`.

## [v3.13.0](https://github.com/obsidian-nvim/obsidian.nvim/releases/tag/v3.13.0) - 2025-07-28

### Added

- Added function `obsidian.api.set_checkbox`
  - api function `set_checkbox [state]` takes an optional state param, if no param is
    passed then it takes the next char input as the state and validates that
    against `Obsidian.opts.checkbox.order`
- Allow custom directory and ID logic for templates
- When filling out a template with user-provided substitution functions, pass a "context" object to each invocation so that users can respond accordingly.
  - Added `obsidian.InsertTemplateContext` and `obsidian.CloneTemplateContext` as these new "context" objects.
- Github workflow and `make types` now use `lua-language-server` to check type issues.
- Added the `completion.create_new` option to allow for disabling new note creation in the picker.
- Added `makefile types` target to check types via lua-ls.
- New `obsidian.config` type for user config type check.
- More informative healthcheck.
- A guide to embed images for both viewing in neovim and obsidian app: <https://obsidian-nvim.github.io/obsidian.nvim/Images>
- Added `check_buffers` option to `Note.write` and `Note.save` for automatically reloading buffers with `checktime` after writing them to disk
- Added footer options.
- Added default mappings: `]o` and `[o`, for navigating links in note.
- Support pasting image to sub directory in current directory.
- Reimplement `Obsidian rename` with `vim.lsp`.
- Support parsing `title` frontmatter property.

### Changed

- Remove `itertools.lua` in favor of `vim.iter`.
- Commands are now context sensitive (mode and if in note).
- Remove `debug` command and lazy log functions, and point user to `checkhealth obsidian`.
- Remove `mappings.lua`, see: <https://obsidian-nvim.github.io/obsidian.nvim/Keymaps>
- Moved `daily` as its own module instead of client method.
- Refactor the `util` module.
- Refactor several note functionalities from `Client` into `Note`:

  | Client (old)          | Note (new)              |
  | --------------------- | ----------------------- |
  | `write_note`          | `write`                 |
  | `create_note`         | `create`                |
  | `open_note`           | `open`                  |
  | `parse_title_id_path` | `resolve_title_id_path` |
  | `new_note_id`         | `generate_id`           |
  | `new_note_path`       | `_generate_path`        |

- Refactor `Client:create_note` → `Note:create` and `Client:write_note` → `Note:write`
- Use `vim.defaulttable` instead of custom impl.
- Remove the class `obsdian.CallbackManager`, but callback system is not changed.
- Remove `api.insert_text`, use `vim.api.nvim_put`
- change `clipboard_is_img` to use `vim.fn.system` instead of `io.popen` to get the output of the command with awareness of the shell variables.
- use `run_job` wrap with `bash` to run `save_clipboard_image` async for Wayland sessions to avoid data corruption.
- Use a `Obsidian` global variable to hold the state instead of client.
- `opts.img_text_func` has an obsidian app compatibility, and only accept one path argument.
- Moved `client:apply_async` -> `api.dir`
- Deprecate `statusline` options and `vim.g.obsidian` in favor of `footer` options and `vim.b.obsidian_footer`.
- Moved `client:switch_workspace` -> `Workspace.switch`
- Moved `client:follow_link_async` -> `api.follow_link`
- Moved `client:resolve_note_async` -> `search.resolve_note_async`
- Moved `client:find_notes_async` -> `search.find_notes_async`
- `Obsidian toggle_checkbox` will only be triggered in correct context, in `paragraph` and `list` ts nodes.
- `opts.checkbox.create_new` to configure whether insert new checkbox
- Don't depend on plenary anymore!

### Fixed

- Fixed improper tmp-file creation during template tests
- Only error once if template folder is not found.
- Fixed corrupted text when custom variables appear more than once in a template file (#198)
- Add further checks to void false positives when finding tags
- Off-by-one bug when avoiding tag in code blocks
- Make tag picker case insensitive
- `ObsidianPasteImg` will now work on Wayland sessions
- Handle error exit code from git in get_plugin_info
- Fixed incorrect usage of `Note.create` in `daily_notes`.
- Fixed tag completion for blink.cmp and improved frontmatter tag handling
- Fixed to allow numbers in note IDs.
- Fixed ignore subdirectories specified in `daily_notes.date_format`
- Fixed not make sure template folder exists.
- Refactored workspace module for a better api.
- Fixed types in `opts.workspaces[*].overrides` to all be optional.

## [v3.12.0](https://github.com/obsidian-nvim/obsidian.nvim/releases/tag/v3.12.0) - 2025-06-05

### Added

- Allow users to have a period in the note ID as in a [Johnny.Decimal](https://johnnydecimal.com/) format.
- Added `make types` target to check types via lua-ls.
- Added `.github/pull_request_template.md` to make contributing simpler.
- Added `backlinks` module with the associated `obsidian.config.BacklinkOpts`.
  - Added `parse_headers` toggle that disables markdown header parsing for `ObsidianBacklinks`.
- Added `open` module for `Obsidian open` related options.
- Added autocmd events for user scripting, see [wiki](https://obsidian-nvim.github.io/obsidian.nvim/Autocmds).
- Added `opts.ui.ignore_conceal_warn` option to ignore conceal-related warnings.
- Added `vsplit_force` and `hsplit_force` open strategies. These will always open a vertical/horizontal split if the file is not already in the adjacent split.

### Changed

- Remove `itertools.lua` in favor of `vim.iter`.
- Configure `foldmethod`, `foldexpr`, and `foldlevel` in ftplugin instead of the BufEnter event. This allows user overrides of these configurations.
- Remove `fillchars`, `foldtext`, and `smoothscroll` configurations.
- Refactored `path.lua` to use more functions from `vim.fs`.
- Relaxed yaml dump quoting condition so that dates are not quoted.
- Update Stylua version from 0.15.1 → 2.1.0.
- Use `vim.deprecate` to show deprecate warnings.
- Deprecate `open_app_foreground`.
- Remove most `plenary.nvim` usage.
- Use `io` functions instead of `File` class

### Fixed

- Allow multiword note title in `new_from_template`.
- Allow `@` in urls to better open youtube links.
- Fixed types in `_snacks.lua`.
- Fixed command documentation.
- Fixed compatibility issue in using `vim.fs`
- Fixed default open func

## [v3.11.0](https://github.com/obsidian-nvim/obsidian.nvim/releases/tag/v3.11.0) - 2025-05-04

### Added

- Added a statusline component provider similar to Obsidian app.
- Added default `image_name_func` similar to Obsidian's.
- Added support `text/uri-list` to `ObsidianPasteImg`.
- Added support for obsidian style `%%` comment.
- Added `opts.daily_notes.workdays_only` option which, when false, adds support for weekend daily notes.
- Added configuration option `completion.match_case`, allowing removal of duplicates when note case does not match search string case. Defaults to true for non-breaking behavior.

### Changed

- Moved all commands into one `:Obsidian` command.
- Added `opts.legacy_commands` option which enables the old commands.
- `ObsidianToggleCheckbox` now works in visual mode for multiline toggle.
- `ObsidianRename` input field is pre-filled filled with the current note id to ease renaming.
- Improved type annotations for user commands: add `CommandArgs` type.
- `follow_url_func` and `follow_img_func` defaults to `vim.ui.open`
- `smart_action` now can also toggle heading folds.
- `Obsidian new_from_template` accepts an optional `TEMPLATE` argument.

### Fixed

- Enhanced completion menu to correctly display and handle non-English (ex. Korean) file names and tags in link, fixing Unicode encoding issues
- Fixed bug where `ObsidianRename` did not update the note_id if run in current buffer and not remove the old buffer
- Fixed `<C-x>` not working after command merging
- Fixed `blink.cmp` new notes source completion not working properly
- Fixed `blink.cmp` off by one insert start position
- Fixed `ObsidianNew`, `ObsidianRename`, and `ObsidianPasteImg` not to evaluate backticked substrings in its arguments, disabling `-complete=file`

## [v3.10.0](https://github.com/obsidian-nvim/obsidian.nvim/releases/tag/v3.10.0) - 2025-04-12

### Added

- Added `opts.follow_img_func` option for customizing how to handle image paths.
- Added better handling for undefined template fields, which will now be prompted for.
- Added support for the [`snacks.picker`](https://github.com/folke/snacks.nvim/blob/main/docs/picker.md) picker.
- Added support for the [`blink.cmp`](https://github.com/Saghen/blink.cmp) completion plugin.
- Added health check module
- Added a minimal sandbox script `minimal.lua`

### Changed

- Renamed `opts.image_name_func` to `opts.attachments.img_name_func`.
- Default to not activate ui render when `render-markdown.nvim` or `markview.nvim` is present
- `smart_action` shows picker for tags (`ObsidianTag`) when cursor is on a tag
- `ObsidianToggleCheckbox` now works with numbered lists
- `Makefile` is friendlier: self-documenting and automatically gets dependencies
- Default to not activate ui render when `render-markdown.nvim` or `markview.nvim` is present.

### Fixed

- Fixed an edge case with collecting backlinks.
- Fixed typo in `ObsidianPasteImg`'s command description
- Fixed the case when `opts.attachments` is `nil`.
- Fixed bug where `ObsidianNewFromTemplate` did not respect `note_id_func`
- Fixed bug where parser treats "Nan" as a number instead of a string

## [v3.9.0](https://github.com/epwalsh/obsidian.nvim/releases/tag/v3.9.0) - 2024-07-11

### Added

- Added `:ObsidianTOC` command for loading the table of contents of the current note into a picker list.
- Added `:ObsidianNewFromTemplate` command. This command creates a new note from a template.

### Fixed

- Fixed bug where `opts.search_max_lines` was not propagated through some client methods.

## [v3.8.1](https://github.com/epwalsh/obsidian.nvim/releases/tag/v3.8.1) - 2024-06-26

### Fixed

- Removed duplicate suggestions in completion of references.

## [v3.8.0](https://github.com/epwalsh/obsidian.nvim/releases/tag/v3.8.0) - 2024-06-21

### Added

- Added relative to root markdown links as search pattern for backlinks.
- Added configuration option `daily_notes.default_tags` for customizing (or removing) the default tags given to new daily notes.

### Fixed

- Searching for notes by file name is case insensitive.

## [v3.7.14](https://github.com/epwalsh/obsidian.nvim/releases/tag/v3.7.14) - 2024-06-04

### Added

- Added config option `ui.max_file_length` to disable the UI for files with more than this many lines. Defaults to 5000.
- Added config option `search_max_lines` (defaults to 1000) for controlling the max number of lines read from disk from note files during certain searches.
- Added FreeBSD support to `ObsidianPasteImg` command.

### Changed

- Optimization: only show completions for blocks/anchors when prompted with `#`.

## [v3.7.13](https://github.com/epwalsh/obsidian.nvim/releases/tag/v3.7.13) - 2024-05-31

### Fixed

- Made workspace detection more robust.
- Fixed regression where frontmatter is updated in template files.
- Fixed finding backlinks with URL-encoded path references.
- Fixed using templates with frontmatter when `disable_frontmatter` is set to true. Previously the frontmatter would be removed when the template was inserted, now it will be kept unchanged.
- Add compatibility for NVIM 0.11.
- Fixed warnings when renaming a note using dry-run.
- Fixed handling check boxes with characters that have a special meaning in regular expressions (e.g. "?").
- `Client:create_note()` will always ensure the parent directory exists, even when not writing the note itself to disk, to avoid downstream issues (see #600).
- Identify `mailto:` links as URLs.

## [v3.7.12](https://github.com/epwalsh/obsidian.nvim/releases/tag/v3.7.12) - 2024-05-02

### Changed

- Renamed config field `templates.subdir` to `templates.folder` (`subdir` still supported for backwards compat).
- You can now use a templates folder outside of your vault.

## [v3.7.11](https://github.com/epwalsh/obsidian.nvim/releases/tag/v3.7.11) - 2024-04-30

### Added

- Added an optional line number argument for `util.toggle_checkbox()`, that defaults to the current line.

### Fixed

- Ensure toggle checkbox mapping uses checkbox configuration.
- Don't use last visual selection when in normal mode with `:ObsidianTags`.
- Fixed a normalization issue with windows paths.

## [v3.7.10](https://github.com/epwalsh/obsidian.nvim/releases/tag/v3.7.10) - 2024-04-19

### Fixed

- Fixed bug with OS detection introduced by 6ffd1964500d24c1adde3c88705b146d9c415207.

## [v3.7.9](https://github.com/epwalsh/obsidian.nvim/releases/tag/v3.7.9) - 2024-04-18

### Fixed

- Fixed an issue where template insertion occurred below the intended line, it now correctly inserts at the current line.
- Fixed `:ObsidianOpen` issue on WSL OS name identifier check with different release name case.
- Ensure ID of daily notes is always equal to the stem of the path.

### Changed

- Don't insert a default alias for daily notes when `daily_notes.alias_format` is `nil`.

## [v3.7.8](https://github.com/epwalsh/obsidian.nvim/releases/tag/v3.7.8) - 2024-04-09

### Fixed

- Fixed regression with toggle checkbox util/mapping.

## [v3.7.7](https://github.com/epwalsh/obsidian.nvim/releases/tag/v3.7.7) - 2024-04-05

### Fixed

- Removed excessive logging when running `:ObsidianToday` command with a defined template, resulting in cleaner output and a more streamlined user experience.

## [v3.7.6](https://github.com/epwalsh/obsidian.nvim/releases/tag/v3.7.6) - 2024-04-01

### Fixed

- Ensure fields transferred to new note when cloning from template.
- Fixed bug with YAML parser where it would fail to parse field names with spaces in them.
- Fixed bug with YAML parser where it would incorrectly identity comments.

### Added

- Added a smart action mapping on `<CR>`, that depends on the context. It will follow links or toggle checkboxes.

### Changed

- Added `order` field to `ui.checkboxes` config fields that determines the order in which the different checkbox characters are cycled through via `:ObsidianToggleCheckbox` and the smart action.

## [v3.7.5](https://github.com/epwalsh/obsidian.nvim/releases/tag/v3.7.5) - 2024-03-22

### Fixed

- Fixed bug with created new notes from `nvim-cmp` on Linux.

## [v3.7.4](https://github.com/epwalsh/obsidian.nvim/releases/tag/v3.7.4) - 2024-03-19

### Fixed

- Don't open picker for tags when there aren't any matches.
- Fixed overwriting frontmatter when creating daily note with template.
- Fixed default date format for the alias of daily notes.
- Made buffer open strategy more robust.

## [v3.7.3](https://github.com/epwalsh/obsidian.nvim/releases/tag/v3.7.3) - 2024-03-13

### Changed

- Add indicator to entries that don't exist yet in `:ObsidianDailies` picker list.

### Fixed

- Fixed `img_text_func` example in README.
- When following intra-note links, such as with a table of contents, load the note from the buffer to resolve anchor/block links instead of from file.

## [v3.7.2](https://github.com/epwalsh/obsidian.nvim/releases/tag/v3.7.2) - 2024-03-12

### Changed

- `:ObsidianNew` won't write the new note to disk, it will only populate the buffer.

### Fixed

- Fixed renaming when passing file path
- Make `Client:resolve_note` fall back to fuzzy matching when there are no exact matches.

## [v3.7.1](https://github.com/epwalsh/obsidian.nvim/releases/tag/v3.7.1) - 2024-03-09

### Fixed

- Fixed regression with `:ObsidianExtractNote`.
- Fixed regression of edge case when paths are passed to `:ObsidianNew`.
- Don't write frontmatter when frontmatter table is empty.

## [v3.7.0](https://github.com/epwalsh/obsidian.nvim/releases/tag/v3.7.0) - 2024-03-08

There's a lot of new features and improvements here that I'm really excited about 🥳 They've improved my workflow a ton and I hope they do for you too. To highlight the 3 biggest additions:

1. 🔗 Full support for header anchor links and block links! That means both for following links and completion of links. Various forms of anchor/block links are support. Here are a few examples:
   - Typical Obsidian-style wiki links, e.g. `[[My note#Heading 1]]`, `[[My note#Heading 1#Sub heading]]`, `[[My note#^block-123]]`.
   - Wiki links with a label, e.g. `[[my-note#heading-1|Heading 1 in My Note]]`.
   - Markdown links, e.g. `[Heading 1 in My Note](my-note.md#heading-1)`.

   We also support links to headers within the same note, like for a table of contents, e.g. `[[#Heading 1]]`, `[[#heading-1|Heading]]`, `[[#^block-1]]`.

1. 📲 A basic callback system to let you easily customize obisidian.nvim's behavior even more. There are currently 4 events: `post_setup`, `enter_note`, `pre_write_note`, and `post_set_workspace`. You can define a function for each of these in your config.
1. 🔭 Improved picker integrations (especially for telescope), particular for the `:ObsidianTags` command. See <https://github.com/epwalsh/obsidian.nvim/discussions/450> for a demo.

Full changelog below 👇

### Added

- Added a configurable callback system to further customize obsidian.nvim's behavior. Callbacks are defined through the `callbacks` field in the config:

  ```lua
  callbacks = {
    -- Runs at the end of `require("obsidian").setup()`.
    ---@param client obsidian.Client
    post_setup = function(client) end,

    -- Runs anytime you enter the buffer for a note.
    ---@param client obsidian.Client
    ---@param note obsidian.Note
    enter_note = function(client, note) end,

    -- Runs anytime you leave the buffer for a note.
    ---@param client obsidian.Client
    ---@param note obsidian.Note
    leave_note = function(client, note) end,

    -- Runs right before writing the buffer for a note.
    ---@param client obsidian.Client
    ---@param note obsidian.Note
    pre_write_note = function(client, note) end,

    -- Runs anytime the workspace is set/changed.
    ---@param client obsidian.Client
    ---@param workspace obsidian.Workspace
    post_set_workspace = function(client, workspace) end,
  }
  ```

- Added configuration option `note_path_func(spec): obsidian.Path` for customizing how file names for new notes are generated. This takes a single argument, a table that looks like `{ id: string, dir: obsidian.Path, title: string|? }`, and returns an `obsidian.Path` object. The default behavior is equivalent to this:

  ```lua
  ---@param spec { id: string, dir: obsidian.Path, title: string|? }
  ---@return string|obsidian.Path The full path to the new note.
  note_path_func = function(spec)
    local path = spec.dir / tostring(spec.id)
    return path:with_suffix ".md"
  end
  ```

- Added config option `picker.tag_mappings`, analogous to `picker.note_mappings`.
- Added `log` field to `obsidian.Client` for easier access to the logger.
- Added ability to follow anchor and block links.
- Added completion support for anchor and block links. Note that this requires you to update your `wiki_link_func` and `markdown_link_func` in your config to handle anchors and blocks. See the configuration example in the README.
- You can set `wiki_link_func` to a one of the following strings to use a builtin function:
  - `"use_alias_only"`, e.g. `[[Foo Bar]]`
  - `"prepend_note_id"`, e.g. `[[foo-bar|Foo Bar]]`
  - `"prepend_note_path"`, e.g. `[[foo-bar.md|Foo Bar]]`
  - `"use_path_only"`, e.g. `[[foo-bar.md]]`
- Added command `:ObsidianDailies` for opening a picker list of daily notes.

### Changed

- Renamed config option `picker.mappings` to `picker.note_mappings`.

### Fixed

- Fixed consistency in frontmatter between opening daily notes with or without a template
- Fixed issue with `:ObsidianOpen` on windows.
- Respect telescope.nvim themes configured by user.
- Make tags completion more efficient (less CPU time!).
- Added file/directory completion to image name prompt from `:ObsidianPasteImg`.
- Handle prompt cancellation gracefully.
- Fix lua diagnostic warnings about missing fields in the configuration.
- Made `Client:resolve_note()` more robust to when the search term is a file name.

## [v3.6.1](https://github.com/epwalsh/obsidian.nvim/releases/tag/v3.6.1) - 2024-02-28

### Added

- Added configuration option `attachments.confirm_img_paste: boolean` to allow users to control whether they are prompted for confirmation when pasting an image.

### Fixed

- Only show unique links in buffer with `:ObsidianLinks`.

## [v3.6.0](https://github.com/epwalsh/obsidian.nvim/releases/tag/v3.6.0) - 2024-02-27

Various bug fixes and Lua API improvements.

### Changed

- Deprecated `Client:new_note()` in favor of `Client:create_note()`.
- Changed API of `Client:apply_async()` to take a table of options in place of the 2nd and 3rd arguments.
- Changed API of `Note:save()` to take a table of options.

### Fixed

- Ignore things that looks like tags within code blocks.
- Fixed bug with pasting images.

## [v3.5.3](https://github.com/epwalsh/obsidian.nvim/releases/tag/v3.5.3) - 2024-02-25

### Fixed

- Fixed regression with cloning templates where a directory was created instead of a file.

## [v3.5.2](https://github.com/epwalsh/obsidian.nvim/releases/tag/v3.5.2) - 2024-02-25

### Fixed

- Fixed os selection in `ObsidianOpen` command.

## [v3.5.1](https://github.com/epwalsh/obsidian.nvim/releases/tag/v3.5.1) - 2024-02-24

Minor internal improvements.

## [v3.5.0](https://github.com/epwalsh/obsidian.nvim/releases/tag/v3.5.0) - 2024-02-23

### Added

- Added CI testing for Windows.

### Changed

- (internal) Replaced all uses of `plenary.path` with a custom `obsidian.path` class that stays more true to the Python pathlib API and should be more reliable across operating systems.

### Fixed

- If you have `new_notes_location="current_dir"` but you're not inside of a vault, the new note will be created in your vault instead of the current (buffer) directory.
- Fixed a regression where note titles were not considered for autocomplete when the title was not part of the frontmatter (only an H1 header).
- Escaped tags (e.g. `\#notatag`) will no longer come up in tag searches.

## [v3.4.1](https://github.com/epwalsh/obsidian.nvim/releases/tag/v3.4.1) - 2024-02-22

### Fixed

- Ensure old buffer is removed when renaming current note.

## [v3.4.0](https://github.com/epwalsh/obsidian.nvim/releases/tag/v3.4.0) - 2024-02-21

### Added

- Added client methods `Client:find_backlinks()` and `Client:find_backlinks_async()`.
- Added client method `Client:open_note()` for open a note in a buffer.

### Changed

- `:ObsidianBacklinks` and `:ObsidianTags` now open your preferred picker instead of a separate buffer.
- Improved `cmp_obsidian` doc/preview text.

### Fixed

- Fixed `:ObsidianExtractNote` when usual visual line selection ("V").
- Fixed "hsplit" open strategy.

## [v3.3.1](https://github.com/epwalsh/obsidian.nvim/releases/tag/v3.3.1) - 2024-02-18

### Fixed

- Fixed inserting templates when the templates directory structure is nested.

## [v3.3.0](https://github.com/epwalsh/obsidian.nvim/releases/tag/v3.3.0) - 2024-02-17

### Added

- Support for `file:/` and `file:///` Urls.
- Added configuration options `wiki_link_func` and `markdown_link_func` for customizing how links are formatted.

### Fixed

- Urls ending in `/` were not detected.
- Fixed small bug with toggle checkbox mapping where lines that started with a wiki link or md link were misclassified.

### Changed

- Config options `completion.prepend_note_id`, `completion.prepend_note_path`, and `completion.use_path_only` are now deprecated. Please use `wiki_link_func` and `markdown_link_func` instead.
- Moved configuration option `completion.preferred_link_style` to top-level `preferred_link_style`.
- Moved configuration option `completion.new_notes_location` to top-level `new_notes_location`.

## [v3.2.0](https://github.com/epwalsh/obsidian.nvim/releases/tag/v3.2.0) - 2024-02-13

### Added

- Added `:ObsidianLinks` command.
- Added `:ObsidianExtractNote` command.

### Fixed

- Improved how we get visual selection for certain commands.

## [v3.1.0](https://github.com/epwalsh/obsidian.nvim/releases/tag/v3.1.0) - 2024-02-12

### Added

- Added descriptions to all commands.

### Changed

- Major internal refactoring / improvements for how we integrate with pickers.
- Configuration option `finder` and `finder_mappings` have been consolidated into `picker = { name: string, mappings: { ... } }`.
- When `:ObsidianWorkspace` is called without any arguments, obsidian.nvim will open your picker to select a workspace to switch to.

### Fixed

- Resolve workspace path when behind symlinks.

### Removed

- Removed support for `fzf.vim` as a picker (`fzf-lua` is still supported).

## [v3.0.0](https://github.com/epwalsh/obsidian.nvim/releases/tag/v3.0.0) - 2024-02-09

⚠️ POTENTIALLY BREAKING CHANGES! PLEASE READ BELOW ⚠️

### Added

- Added support for "dynamic" workspaces where the workspace `path` field is a function instead of a `string` / `Path`. See [PR #366](https://github.com/epwalsh/obsidian.nvim/pull/366).

### Changed

- Changed behavior of workspace detection. When you have multiple workspaces configured, obsidian.nvim will now automatically switch workspaces when you open a buffer in a different workspace. See [PR #366](https://github.com/epwalsh/obsidian.nvim/pull/366).
- Various changes to the `Workspace` Lua API. See [PR #366](https://github.com/epwalsh/obsidian.nvim/pull/366).
- Changed the behavior of the default frontmatter function so it no longer automatically adds the title of the note as an alias. See the `note_frontmatter_func` example in the README if you want the old behavior.

### Removed

- Removed configuration option `detect_cwd`. This wasn't well-defined before and is no longer relevant with the new workspace detection behavior. See [PR #366](https://github.com/epwalsh/obsidian.nvim/pull/366).

### Fixed

- Fixed two bugs with creating new notes through `:ObsidianFollowLink` (and `gf`) where it wouldn't respect the `completion.new_notes_location` settings, and wouldn't respect paths in certain formats.

## [v2.10.0](https://github.com/epwalsh/obsidian.nvim/releases/tag/v2.10.0) - 2024-02-05

### Added

- Added note field `Note.title` to provide more useful info for `note_frontmatter_func`.
- Added client method `Client:format_link()` for creating markdown / wiki links.
- Added telescope action to insert a note link in certain finder scenarios.

### Fixed

- Fixed parsing header with trailing whitespace (<https://github.com/epwalsh/obsidian.nvim/issues/341#issuecomment-1925445271>).

## [v2.9.0](https://github.com/epwalsh/obsidian.nvim/releases/tag/v2.9.0) - 2024-01-31

### Added

- Added configuration option `image_name_func: (fun(): string)|?` for customizing the default image name/prefix when pasting images via `:ObsidianPasteImg`.
- Added client method `Client:current_note()` to get the note corresponding to the current buffer.
- Added client method `Client:list_tags()` for listing all tags in the vault, along with async version `Client:list_tags_async(callback: fun(tags: string[]))`.
- Added note method `Note.add_field(key: string, value: any)` to add/update an additional field in the frontmatter.
- Added note method `Note.get_field(key: string)`.
- Added note method `Note.save_to_buffer(bufnr: integer|?, frontmatter: table|?)` for saving the frontmatter to a buffer.

### Changed

- `:ObsidianTags` command can take a visual selection or look for a tag under the cursor instead of explicitly provided arguments.

## [v2.8.0](https://github.com/epwalsh/obsidian.nvim/releases/tag/v2.8.0) - 2024-01-26

### Added

- Added `:ObsidianTags` command.

### Changed

- Changed API of client methods `Client:find_tags()` and `Client:find_tags_async()`. The return value (or value passed to the callback) is now a list of objects representing the location of tags found. These objects have the following fields: `tag: string`, `path: string|Path`, `line: integer`.

### Fixed

- Fixed a YAML parsing issue with unquoted URLs in an array item.
- Fixed an issue on Windows when cloning a template into a new note. The root cause was this bug in plenary: <https://github.com/nvim-lua/plenary.nvim/issues/489>. We've added a work-around.

## [v2.7.1](https://github.com/epwalsh/obsidian.nvim/releases/tag/v2.7.1) - 2024-01-23

### Fixed

- Fixed powershell command for `:ObsidianPasteImg` in wsl
- Fixed bug with YAML parser that led to incorrectly parsing double-quoted strings with escaped quotes inside.

## [v2.7.0](https://github.com/epwalsh/obsidian.nvim/releases/tag/v2.7.0) - 2024-01-19

### Fixed

- Fixed fzf-lua implementation of insert template and linking.
- Fixed minor bug with `cmp_obsidian_new`.

### Added

- Added support for parsing single aliases specified as a string, not a list, in frontmatter. E.g. `aliases: foo` as opposed to `aliases: [foo]`. Though when the frontmatter is saved it will always be saved as a YAML list, so `aliases: foo` gets saved as `aliases: [foo]` (or equivalent).
- Added `Client` methods `Client:apply_async()` and `Client:apply_async_raw()`.

## [v2.6.1](https://github.com/epwalsh/obsidian.nvim/releases/tag/v2.6.1) - 2024-01-16

### Added

- Added extmarks that conceal "-", "\*", or "+" with "•" by default. This can turned off by setting `.ui.bullets` to `nil` in your config.

### Fixed

- Fixed bug with resolving the vault-relative path when the vault is behind a symlink.
- Fixed bug with completion after changing workspaces.

## [v2.6.0](https://github.com/epwalsh/obsidian.nvim/releases/tag/v2.6.0) - 2024-01-09

### Changed

- Creating new notes via `:ObsidianFollowLink` now matches the behavior of `:ObsidianLinkNew`, where the new note will be placed in the same directory as the current buffer note. This doesn't affect you if you use a flat directory structure for all of your notes.
- `:ObsidianRename` will prompt for the new title/ID/path if not given as an argument.

### Added

- `:ObsidianFollowLink` now takes an optional "open strategy" argument. For example `:ObsidianFollowLink vsplit` or `:ObsidianFollowLink vsp` opens the note in a vertical split.
- Added client method `Client:command(...)` for running commands directly. For example: `:lua require("obsidian").get_client():command("ObsidianNew", { args = "Foo" })`.
- Added vim docs for the Lua API. See `:help obsidian-api` or `:help obsidian.Client`.
- Added the option to create notes with a mapping from the telescope finder with `:ObsidianQuickSwitch` and `:ObsidianSearch`.
- Added client methods `Client:find_files()` and `Client:find_files_async()` for finding non-markdown files in the vault.

### Fixed

- Fixed bug with YAML encoder where strings with a colon followed by whitespace were not quoted.
- Parent directories are created when using a template (for example, for daily notes).
- Fixed bug with finder/picker in `:ObsidianLink` when current working directory is not vault root.
- `:ObsidianFollowLink` will now work when the link contains spaces encoded with "%20" (as they are in URLs) to match the behavior of the Obsidian app.

## [v2.5.3](https://github.com/epwalsh/obsidian.nvim/releases/tag/v2.5.3) - 2024-01-02

### Fixed

- Removed some errant print statements.

## [v2.5.2](https://github.com/epwalsh/obsidian.nvim/releases/tag/v2.5.2) - 2024-01-02

### Fixed

- Fixed bug with `Client:resolve_note()` that missed checking the parent directory of the current buffer.
- Made gathering backlinks work with links of different forms, like Markdown or Wiki with just an alias.

## [v2.5.1](https://github.com/epwalsh/obsidian.nvim/releases/tag/v2.5.1) - 2024-01-01

### Fixed

- Fixed a bug on Linux where we call a restricted function in an async context.
- Fixed bug with resolving relative path in vault when path is already relative.

## [v2.5.0](https://github.com/epwalsh/obsidian.nvim/releases/tag/v2.5.0) - 2023-12-30

### Added

- Added Lua API methods `Client:set_workspace(workspace: obsidian.Workspace)` and `Client:switch_workspace(workspace: string|obsidian.Workspace)`.
- Added the ability to override settings per workspace by providing the `overrides` field in a workspace definition. For example:

  ```lua
  require("obsidian").setup {
    workspaces = {
      {
        name = "personal",
        path = "~/vaults/personal",
      },
      {
        name = "work",
        path = "~/vaults/work",
        -- Optional, override certain settings.
        overrides = {
          notes_subdir = "notes",
        },
      },
    },

    -- ... other options ...
  }
  ```

### Fixed

- Made workspace API more robust.
- Template substitutions are done lazily and only generated once per line.
- Fixed search functionality with `fzf.vim` as a finder when the vault name contains characters that need to be escaped, such as spaces.
- Fixed a bug with ext marks for references inside of frontmatter.

## [v2.4.0](https://github.com/epwalsh/obsidian.nvim/releases/tag/v2.4.0) - 2023-12-19

### Added

- Added support for [Mini.Pick](https://github.com/echasnovski/mini.pick) as another alternative to telescope.nvim.

### Fixed

- Templates directory location follows the workspace now.
- Fixed bug with completion when `min_chars = 1` and you start typing an empty check box.

### Changed

- Replaced `Client.templates_dir` field with `Client:templates_dir()` function.
- `:ObsidianLink` will now open your finder when the initial search comes up empty or ambiguous.
- Improve logging when `client:vault_relative_path()` fails in `cmp_obsidian_new`.

## [v2.3.1](https://github.com/epwalsh/obsidian.nvim/releases/tag/v2.3.1) - 2023-12-03

### Added

- Added `Client:update_ui()` method.
- Assigned enum type `obsidian.config.OpenStrategy` to `config.open_notes_in`.
- `disable_frontmatter` now can be a function taking the filename of a note (relative to the vault root) to determine whether the note's frontmatter can be managed by obsidian.nvim or not.

### Changed

- `Client:daily_note_path()` now takes a datetime integer instead of an ID string.
- Template substitutions can now handle multiple lines, i.e. you can define custom substitutions that return a string with new line characters.
- The "vsplit" and "hsplit" open strategies for `config.open_notes_in` will now only open a vertical/horizontal split if the window is not already split.

### Fixed

- Fixed URL incorrect in README.md
- Fixed autocmd registration for workspaces.

## [v2.3.0](https://github.com/epwalsh/obsidian.nvim/releases/tag/v2.3.0) - 2023-11-28

### Added

- The command `:ObsidianFollowLink` and the default `gf` pass-through mapping will now follow links to local files that are not notes.
- Added documentation to completion items.

### Changed

- Changed API of `Client` search methods to take a class of options.
- Loading notes when gathering backlinks is now done concurrently.

### Fixed

- Made tags autocompletion more robust by ignoring anchor links (which look like tags) and searching case-insensitive.

## [v2.2.0](https://github.com/epwalsh/obsidian.nvim/releases/tag/v2.2.0) - 2023-11-23

### Added

- Added completion for tags.
- Added extmarks for tags.
- Added method `get_client()` to get the current obsidian client instance. For example: `:lua print(require("obsidian").get_client():new_note_id("Foo"))`
- Added client methods `find_tags()` and `find_tags_async()`.
- Added extmarks for inline highlighting, e.g. `==highlight this text!==`.

### Changed

- In the backlinks view you can now hit `<ENTER>` within a group to toggle the folding.
- `:ObsidianBacklinks` will now maintain focus to the current window.
- `:ObsidianBacklinks` will now respect the `sort_by` and `sort_reversed` configuration options.

### Fixed

- Removed UI update delay on `BufEnter`.
- Fixed completion bug ([#243](https://github.com/epwalsh/obsidian.nvim/issues/243))

## [v2.1.1](https://github.com/epwalsh/obsidian.nvim/releases/tag/v2.1.1) - 2023-11-20

### Fixed

- Fixed some edge cases with finding references via patterns.

## [v2.1.0](https://github.com/epwalsh/obsidian.nvim/releases/tag/v2.1.0) - 2023-11-18

**Highlights:**

Completion for markdown-style links in addition to Wiki links + more ways to customize how Wiki links are completed! 🔥
We also added support for pasting images into notes with the new command `:ObsidianPasteImg` 📷

### Added

- Added `:ObsidianPasteImg` for pasting images from the clipboard into notes. See the `attachments` configuration option for customizing the behavior of this command. Inspired by [md-img-paste.vim](https://github.com/ferrine/md-img-paste.vim) and [clipboard-image.nvim](https://github.com/ekickx/clipboard-image.nvim).
- Added `completion.prepend_note_path` and `completion.use_path_only` options (mutually exclusive with each other and `completion.prepend_note_id`).
- Added support for completing traditional markdown links instead of just wiki links.

### Changed

- Renamed `opts.ui.tick` to `opts.ui.update_debounce`, but the `tick` field will still be read for backwards compatibility.
- `:ObsidianOpen` will now open wiki links under the cursor instead of always opening the note of the current buffer.
- `:ObsidianBacklinks` will now show backlinks for the note of a wiki link under the cursor instead of always showing backlinks for the note of the current buffer.

### Fixed

- Ensure commands available across all buffers, not just note buffers in the vault.

## [v2.0.0](https://github.com/epwalsh/obsidian.nvim/releases/tag/v2.0.0) - 2023-11-16

**Highlights:**

The long awaited `:ObsidianRename` command is here along with big improvements to our syntax add-ons! Wiki links, external links, and checklists look much better now out-of-the-box and can be easily customized! 🥳

I recommend you use treesitter as a base markdown syntax highlighter, but obsidian.nvim is also compatible with traditional regex syntax highlighting.

### Added

- Added `:ObsidianRename` command.
- Added `:ObsidianTomorrow` command.
- Added optional offset to `:ObsidianToday` command. For example: `:ObsidianToday -1` to go to yesterday's daily note.
- Added configuration option `ui` for customizing obsidian.nvim's additional syntax highlighting and extmarks.
- Improved default additional syntax highlighting / concealing.
- Added default mapping `<leader>ch` for toggling check-boxes.

### Fixed

- Ensure additional syntax highlighting works with latest treesitter.

## [v1.16.1](https://github.com/epwalsh/obsidian.nvim/releases/tag/v1.16.1) - 2023-11-11

### Changed

- Refactored commands module, improved `:ObsidianCheck`.

### Fixed

- Fixed compatibility issue with older versions of Telescope.

## [v1.16.0](https://github.com/epwalsh/obsidian.nvim/releases/tag/v1.16.0) - 2023-11-10

Major internal refactoring to bring performance improvements through async execution of search/find functionality, and general robustness improvements. 🏎️🤠

### Added

- Added `obsidian.async` module for internal use.

### Changed

- Re-implemented the native Lua YAML parser (`obsidian.yaml.native`). This should be faster and more robust now.
- Re-implemented search/find functionality to utilize concurrency via `obsidian.async` and `plenary.async` for big performance gains.
- Made how run shell commands more robust, and we also log stderr lines now.
- Submodules imported lazily.
- Changes to internal module organization.

### Fixed

- Fixed a completion bug (#212).
- Fixed a bug where the frontmatter of daily note template would be overwritten upon inserting the template.
- Skip templates directory when searching for notes.
- Fixed a compatibility issue with the latest `fzf.vim` and made running finders more robust in general.

### Removed

- Removed the `overwrite_mappings` option.

## [v1.15.0](https://github.com/epwalsh/obsidian.nvim/releases/tag/v1.15.0) - 2023-10-20

### Added

- The `overwrite_mappings` option, which sets the mappings in the config even if they already exist
- Added support for multiple vaults (#128)
- Added command to switch between vaults (#60)
- Added configuration option `yaml_parser` (a string value of either "native" or "yq") to change the YAML parser.

### Fixed

- Eliminated silent runtime errors on validation errors in `note.from_lines`.
- Fixed parsing YAML boolean values in frontmatter.
- Fixed parsing implicit null values in YAML frontmatter.

## [v1.14.2](https://github.com/epwalsh/obsidian.nvim/releases/tag/v1.14.2) - 2023-09-25

### Fixed

- Updated recommendation for how to configure mappings.

## [v1.14.1](https://github.com/epwalsh/obsidian.nvim/releases/tag/v1.14.1) - 2023-09-22

### Fixed

- Added back missing `util.find()` function.

## [v1.14.0](https://github.com/epwalsh/obsidian.nvim/releases/tag/v1.14.0) - 2023-09-22

### Added

- Added config option `sort_by` to allow setting search result order by "path", "modified", "accessed", or "created".
- Added config option `sort_reversed` to allow setting search result sort reversed order. The default is `true`.
- Added an extra option for daily notes to allow changing the default title from "%B %-d, %Y" to other strings.
- Added a configuration option `daily_notes.template` for automatically using a specific template when creating a new daily note.
- Adding a configuration option `templates.substitutions` for defining custom template substitutions.

### Changed

- Minor change to the behavior of `:ObsidianNew`. The argument to this command can be in one of 3 different forms which determine the behavior of the command:
  1. A raw title without any path components, e.g. `:ObsidianNew Foo`. In this case the command will pass the title to the `note_id_func` and put the note in the default location.
  2. A title prefixed by a path component, e.g. `:ObsidianNew notes/Foo`. In this case the command will pass the title "Foo" to the `note_id_func` and put the note in the directory of the path prefix "notes/".
  3. An exact path, e.g. `:ObsidianNew notes/foo.md`. In this case the command will put the new note at the path given and the title will be inferred from the filename ("foo").

### Fixed

- A bug when following links when headers have a space.
- Fixed `ObsidianFollowLink` when the note path contains a block link (e.g. `[[foo#^Bar]]`).
- Fixed `:ObsidianOpen` doesn't work in WSL2
  - Use [wsl-open](https://gitlab.com/4U6U57/wsl-open)
- Improved completion start pattern to trigger anytime `[[` is typed.
- Fixed issue with parsing inline lists in YAML frontmatter when the items aren't wrapped in quotes.

## [v1.13.0](https://github.com/epwalsh/obsidian.nvim/releases/tag/v1.13.0) - 2023-08-24

### Added

- Added option `prepend_note_id` to allow disabling id generation for new notes.
- Added `mappings` configuration field.
- Added `open_notes_in` configuration field
- Added `backlinks` options to the config. The default is

  ```lua
  backlinks = {
    -- The default height of the backlinks pane.
    height = 10,
    -- Whether or not to wrap lines.
    wrap = true,
  },
  ```

### Changed

- (internal) Refactored daily note creation.
- obsidian.nvim will now automatically enable the 'gf' passthrough keybinding within your vault unless the 'gf' keybinding has already been overridden by you or another plugin or you override the 'mappings' configuration field.

### Fixed

- Fixed `template_pattern` not escaping special characters.
- Fixed new notes not getting passed args correctly
- Fixed `:ObsidianOpen` when note is in a subdirectory with the same name as the root vault directory.
- Fixed issue where `note_frontmatter_func` option was not used when creating new notes.

## [v1.12.0](https://github.com/epwalsh/obsidian.nvim/releases/tag/v1.12.0) - 2023-07-15

### Added

- Allow user to supply an argument to `ObsidianTemplate` to select a template.

### Changed

- Renamed Lua function `command.insert_template()` to `command.template()` and split the template insert script into a separate function `util.insert_template()`.
- Added `log_level` configuration option to suspend notifications.
- Added `completion.new_notes_location` configuration option to specify where newly created notes are placed in completion.

### Fixed

- Fixed creating new notes when the title of the note contains a path. Now that path will always be treated as relative to the vault, not the `notes_subdir`.
- Fixed `ObsidianFollowLink` when the note path contains a header link (e.g. `[[foo#Bar]]`).

## [v1.11.0](https://github.com/epwalsh/obsidian.nvim/releases/tag/v1.11.0) - 2023-06-09

### Added

- Added configuration option `daily_notes.date_format` (a string) to customize the date format of daily notes.

### Fixed

- Disabled managed frontmatter for files in the templates subdirectory.
- A bug when `disable_frontmatter` is ignored for `ObsidianToday` and `ObsidianYesterday`.
- A bug with `ObsidianTemplate` when using Telescope

## [v1.10.0](https://github.com/epwalsh/obsidian.nvim/releases/tag/v1.10.0) - 2023-05-11

### Added

- Report errors finding vault from `:ObsidianCheckHealth`.
- Added `finder` option for choosing a preferred finder backend.

### Fixed

- Removed annoying "skipped updating frontmatter" message on file write.

## [v1.9.0](https://github.com/epwalsh/obsidian.nvim/releases/tag/v1.9.0) - 2023-04-22

### Added

- Added `open_app_foreground` option to open Obsidian.app in foreground on macOS.
- Added `:ObsidianTemplate` to insert a template, configurable using a `templates` table passed to `setup()`.
- Added support for following links in markdown format
- Added `follow_url_func` option to customize behaviour of following URLs

### Changed

- Use `vim.notify` to echo log messages now.

### Fixed

- Gracefully handle invalid aliases / tags in frontmatter (i.e. values that aren't strings). We'll warn about them and ignore the invalid values.
- Fixed `nvim-cmp` completion for notes that have no `aliases` specified.
- `nvim-cmp` completion will search based on file names now too, not just contents.
- Fixed bug when `nvim-cmp` is not installed.
- Workaround error which prevented users from using `ObsidianOpen` when vault path was configured behind a link
- Detect URLs when following links and ignore them by default.

## [v1.8.0](https://github.com/epwalsh/obsidian.nvim/releases/tag/v1.8.0) - 2023-02-16

### Changed

- [`lua-yaml`](https://github.com/exosite/lua-yaml) no-longer bundled as a git submodule. Code from that project has been copied and modified into it's own Lua submodule of `obsidian`.
- (BREAKING) 'nvim-lua/plenary.nvim' is no-longer bundled, so must be explicitly installed (e.g. Plug 'nvim-lua/plenary.nvim' in your `init.nvim`).

### Fixed

- Fixed a bug where creating a new note with `nvim-cmp` completion
  would cause `nvim-cmp` to stop working.
- Fixed bug where `disable_frontmatter` setting would be ignored for `:ObsidianNew` command.

## [v1.7.0](https://github.com/epwalsh/obsidian.nvim/releases/tag/v1.7.0) - 2023-02-02

### Added

- Added support for [fzf-lua](https://github.com/ibhagwan/fzf-lua) as one of the possible fallbacks for the `:ObsidianQuickSwitch` command.
- Added `:ObsidianQuickSwitch` to fuzzy-find a note by name in telescope/fzf _a la_ <C-O> in Obsidian.
- Added support for [fzf-lua](https://github.com/ibhagwan/fzf-lua) as one of the possible fallbacks for the `:ObsidianSearch` command.
- Added `:ObsidianFollowLink` and companion function `util.cursor_on_markdown_link`
- Added `:ObsidianLink` and `:ObsidianLinkNew` commands.
- Added configuration option `disable_frontmatter` for frontmatter disabling
- Added line-navigation to `:ObsidianOpen` via the Obsidian Advanced URI plugin
- Added `:ObsidianYesterday` command to open/create the previous working day daily note

### Fixed

- Fixed bug with `Note.from_lines` where the given path would be modified in place to be relative to the root, which caused a bug in `:ObsidianFollowLink`.
- Completion for creating new notes via nvim-cmp is now aware of daily notes, so when you start typing todays date in the form of YYYY-MM-DD, you get a "Create new" completion option for today's daily note if it doesn't exist yet.
- Fixed bug where `:ObsidianOpen` blocked the NeoVim UI on Linux.
- `:ObsidianOpen` should now work on Windows.
- Fixed URL encoding of space characters for better compatibility with external applications.
- Made more robust to unexpected types in frontmatter.
- Fixed edge case where frontmatter consisting of exactly one empty field would raise an exception.
- Fixed `:ObsidianFollowLink` not creating a new note when following a dangling link; matches behavior in the official Obsidian app.
- Fixed handling spaces in configured vault directory.
- Fixed `:ObsidianFollowLink` not considering the vault's root directory.
- Fixed bug where the note ID in the YAML frontmatter wasn't updated after the file is renamed.
- Fixed `require` module name syntax; see #93 for explanation.

### Changed

- The new note completion source will now create the new note in the same directory as the current note, regardless of the `notes_subdir` setting.

## [v1.6.1](https://github.com/epwalsh/obsidian.nvim/releases/tag/v1.6.1) - 2022-10-17

### Fixed

- Ensured vault directory along with optional notes and daily notes subdirectories are added to vim's `path` so you can `gf` to files in those directories.

## [v1.6.0](https://github.com/epwalsh/obsidian.nvim/releases/tag/v1.6.0) - 2022-10-14

### Added

- Added support for arbitrary fields in YAML frontmatter.
- Added configuration option `note_frontmatter_func` for customizing the YAML frontmatter of your notes. This can be set to a function that takes a single argument - an `obsidian.Note` object - and returns a YAML-serializable table.

### Changed

- Added folding and custom highlighting to backlinks window, and fixed window height.
- When the title of a note is changed, the title will automatically be added to note's aliases in the frontmatter on save.

### Fixed

- Fixed autocomplete functionality to be less sensitive to case.
- Made YAML frontmatter dumping functionality more robust.

## [v1.5.0](https://github.com/epwalsh/obsidian.nvim/releases/tag/v1.5.0) - 2022-10-12

### Changed

- Improved `:ObsidianBacklinks` command to use its own buffer type instead of the location list.
  It's now more readable.
- Removed save on write for `:ObsidianNew` and `:ObsidianToday` ([#32](https://github.com/epwalsh/obsidian.nvim/pull/32)).

### Fixed

- `:ObsidianOpen` now works on Linux.

## [v1.4.0](https://github.com/epwalsh/obsidian.nvim/releases/tag/v1.4.0) - 2022-10-11

### Added

- Added `daily_notes` configuration options.
- Added `:ObsidianSearch` command (requires `fzf.vim` or `telescope.nvim`).

### Fixed

- Fixed a bug with `:ObsidianOpen` ([#19](https://github.com/epwalsh/obsidian.nvim/issues/19)).
- Fixed bug with creating a new note with `nvim-cmp` completion where full settings
  weren't taken into account.
- Fixed a bug with `:ObsidianBacklinks` where the paths were incorrect.

## [v1.3.0](https://github.com/epwalsh/obsidian.nvim/releases/tag/v1.3.0) - 2022-09-23

### Changed

- `plenary.nvim` is no longer required to be installed separately. It's now bundled as a submodule.

## [v1.2.1](https://github.com/epwalsh/obsidian.nvim/releases/tag/v1.2.1) - 2022-09-23

### Added

- Added setup configuration option `notes_subdir`. Use this if you want new notes to be put in a specific subdirectory of your vault.

### Changed

- Commands are no-longer setup lazily on `BufEnter` to a markdown file in your vault. Now they'll always be available.

## [v1.2.0](https://github.com/epwalsh/obsidian.nvim/releases/tag/v1.2.0) - 2022-09-22

### Added

- Added `:ObsidianNew` command for creating a new note with a given title.
- Added setup configuration option `note_id_func`, which can be set to a custom function for generating new note IDs. The function should take a single optional string argument, a title of the note, and return a string. The default method for generating new note IDs is to generate a Zettelkasten-like ID using a timestamp and some random letters.

## [v1.1.1](https://github.com/epwalsh/obsidian.nvim/releases/tag/v1.1.1) - 2022-08-22

### Fixed

- Fixed bug when creating new notes. Sometimes this would fail if `~/` wasn't expanded.
- Use HTTPS instead of SSH for `lua_yaml` git submodule.
- Fixed bug with `:ObsidianToday` command, which would fail if you weren't in a named buffer.

## [v1.1.0](https://github.com/epwalsh/obsidian.nvim/releases/tag/v1.1.0) - 2022-08-07

### Added

- Added `:ObsidianBacklinks` command for getting a location list of references to the current note.

### Fixed

- Fixed issue where completion wouldn't be triggered for "hashtag" form of a reference: `#[[...`
- Generalized syntax file so as to not override colorscheme.

## [v1.0.0](https://github.com/epwalsh/obsidian.nvim/releases/tag/v1.0.0) - 2022-08-05

### Added

- Added `:ObsidianOpen` command for opening a note in Obsidian (only works on MacOS for now).

## [v0.1.0](https://github.com/epwalsh/obsidian.nvim/releases/tag/v0.1.0) - 2022-08-05

### Added

- Initial plugin release
