-- Adapt a borrowed reference index view to ordinary link completion. Only
-- stable note data is reused; ranges, documentation handles and link edits
-- belong to the current request.
local api = require "obsidian.api"
local attachment = require "obsidian.attachment"
local builtin = require "obsidian.builtin"
local docs = require "obsidian.completion.docs"
local refs = require "obsidian.completion.refs"
local fs_util = require "obsidian.util.fs"
local Note = require "obsidian.note"
local Workspace = require "obsidian.workspace"

local M = {}
local rows = setmetatable({}, { __mode = "k" })
local formatted = setmetatable({}, { __mode = "k" })
local attachment_links = setmetatable({}, { __mode = "k" })
local ordered = setmetatable({}, { __mode = "k" })

---Keep the complete candidate set for client-side fuzzy matching. Rows are
---replaced on edits; unchanged notes survive updates to other paths.
function M.notes(view, root)
  local templates = api.templates_dir(Workspace.find(root))
  local exclude = templates and tostring(templates)
  local order = ordered[view]
  if not order or order.revision ~= view.revision or order.exclude ~= exclude then
    local paths = {}
    for path in pairs(view.notes) do
      if not exclude or not fs_util.is_subpath(path, exclude) then
        paths[#paths + 1] = path
      end
    end
    table.sort(paths)
    order = { revision = view.revision, exclude = exclude, paths = paths }
    ordered[view] = order
  end
  local notes = {}
  for _, path in ipairs(order.paths) do
    local row = view.notes[path]
    local note = rows[row]
    if not note or tostring(note.path) ~= path then
      note = Note.from_cache(path, row)
      rows[row] = note
      formatted[note] = { partial = row.partial }
    end
    notes[#notes + 1] = note
  end
  return notes
end

-- Lightweight disk rows omit heading structure and contents. Hydrate only
-- the selected preview, preferring unsaved text. The file may have vanished.
---@param note obsidian.Note
---@return obsidian.Note
function M.preview_note(note)
  local memo = formatted[note]
  local path = note.path
  if not memo or not memo.partial or not path then
    return note
  end
  local buf = vim.fn.bufnr(tostring(path))
  if buf >= 0 and vim.api.nvim_buf_is_loaded(buf) then
    return Note.from_buffer(buf)
  end
  local ok, full = pcall(Note.from_file, path)
  return ok and full or note
end

-- Only memoize built-in formatting of stable identifiers, never callbacks,
-- case variants generated from user input, or request-specific fragments.
function M.format(note, label, dir, link)
  local memo = formatted[note]
  if not memo or type(link.style) == "function" then
    return note:format_link { label = label, dir = dir }
  end
  if memo.dir ~= dir or memo.style ~= link.style or memo.format ~= link.format then
    memo.dir, memo.style, memo.format, memo.links = dir, link.style, link.format, {}
  end
  if not memo.links[label] then
    -- The inventory has already verified vault membership. Short links need
    -- just the basename; the caller expands collisions to qualified links.
    if link.format == "shortest" then
      local render = link.style == "markdown" and builtin.markdown_link or builtin.wiki_link
      memo.links[label] = render { path = vim.fs.basename(tostring(note.path)), label = label }
    else
      memo.links[label] = note:format_link { label = label, dir = dir }
    end
  end
  return memo.links[label]
end

local function unresolved_text(target, label, style)
  -- Keep the destination as written, not the ID a future creation may generate.
  if style == "wiki" then
    local escaped = target:gsub("[%[%]|%%]", function(char)
      return ("%%%02X"):format(char:byte())
    end)
    return "[[" .. escaped .. "]]"
  elseif style == "markdown" then
    return builtin.markdown_link {
      path = target:gsub("%%", "%%25"),
      label = label:gsub("([\\%[%]])", "\\%1"),
    }
  end
  return style { path = target, label = label }
end

---The replacement range starts at `[[`, leaving an existing `!` intact.
function M.extras(view, cc, opts)
  local request = cc.request
  local source = vim.api.nvim_buf_get_name(request.bufnr)
  local items = {}
  local range = {
    start = { line = request.line, character = cc.insert_start },
    ["end"] = { line = request.line, character = cc.insert_end },
  }
  local vault = view.root
  local function add(target, text, detail, references)
    items[#items + 1] = {
      data = references and docs.register(function()
        return table.concat(require "obsidian.reference_preview"(vault, references), "\n")
      end),
      label = text,
      detail = detail,
      filterText = refs.get_filter_text(target),
      sortText = target,
      kind = vim.lsp.protocol.CompletionItemKind.Reference,
      textEdit = { newText = text, range = range },
    }
  end

  local counts = {}
  for path in pairs(view.attachments) do
    local name = vim.fs.basename(path):lower()
    counts[name] = (counts[name] or 0) + 1
  end
  for path, row in pairs(view.attachments) do
    local name = vim.fs.basename(path)
    local format = opts.link.format
    if format == "shortest" and counts[name:lower()] > 1 then
      format = "absolute"
    end
    local style = opts.link.style
    local memo = attachment_links[row]
    if not memo or memo.path ~= path or memo.dir ~= cc.source_dir or memo.style ~= style or memo.format ~= format then
      local text = attachment.format_reference(path, {
        filename = source,
        format = format,
        label = style == "markdown" and name or nil,
      })
      memo = { path = path, dir = cc.source_dir, style = style, format = format, text = text }
      if type(style) ~= "function" then
        attachment_links[row] = memo
      end
    end
    add(name, memo.text, "Attachment")
  end

  for _, missing in ipairs(view.unresolved or {}) do
    local first = missing.references[1]
    -- Don't suggest the auto-paired link currently being typed as its own target.
    local only_self = #missing.references == 1
      and first.filename == source
      and first.lnum == request.line + 1
      and first.col == cc.insert_start + (vim.startswith(first.raw, "!") and 0 or 1)
    if not only_self then
      local target = missing.target
      local relative_path = missing.relative_path
      -- Attachment subpaths and note-local attachment folders move with the source.
      if
        missing.attachment_path
        and vim.fs.dirname(first.filename) ~= cc.source_dir
        and not vim.startswith(target, "/")
        and (target:find("/", 1, true) or vim.startswith(opts.attachments.folder, "."))
      then
        relative_path = missing.attachment_path
      end
      if relative_path then
        target = assert(fs_util.relpath(cc.source_dir, relative_path))
        if not vim.startswith(target, "../") then
          target = "./" .. target
        end
      end
      add(
        target,
        unresolved_text(target, missing.text, opts.link.style),
        missing.attachment and "Unresolved attachment" or "Unresolved link",
        missing.references
      )
    end
  end
  return items
end

return M
