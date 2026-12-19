local log = require "obsidian.log"
local resolvers = require "obsidian.resolvers"

local M = {}

--- A note preview context registered for lazy documentation resolution.
---
---@class obsidian.completion.docs.Entry
---@field note obsidian.Note
---@field label string|?
---@field anchor obsidian.note.HeaderAnchor|?
---@field block obsidian.note.Block|?

---@alias obsidian.completion.docs.Preview obsidian.completion.docs.Entry | fun(): string

--- A registered preview context.
---
---@class obsidian.completion.docs.Record
---@field entry obsidian.completion.docs.Preview

--- Registered preview contexts, keyed by an opaque id that is round-tripped
--- through `CompletionItem.data` by completion clients.
---@type table<integer, obsidian.completion.docs.Record>
local contexts = {}
local context_count = 0

local next_key = 0

--- Maximum number of retained entries from earlier completion requests. A live
--- response may exceed this limit and is never evicted; an oversized backlog is
--- discarded atomically when the next request starts.
local MAX_CONTEXTS = 1024

--- Mark the start of a new completion request.
---
--- Keep a small previous response available for late resolve requests. Clear a
--- larger backlog in constant time rather than evicting entries one by one.
M.begin_request = function()
  if context_count > MAX_CONTEXTS then
    contexts = {}
    context_count = 0
  end
end

--- Register a note preview context or lazy Markdown renderer for a completion item.
---
--- Returns the value to assign to the item's `data` field. Documentation is
--- resolved later, per item, when the client sends `completionItem/resolve`.
---
---@param entry obsidian.completion.docs.Preview
---@return table data
M.register = function(entry)
  next_key = next_key + 1
  local key = next_key
  contexts[key] = { entry = entry }
  context_count = context_count + 1

  return { obsidian_note_preview = key }
end

--- Resolve documentation for a completion item. Existing notes use `note_preview`.
---
--- Items registered by `M.register` get their documentation filled in; all other
--- items are passed through unchanged. When a custom resolver cancels or fails,
--- the built-in rendering is used so documentation never disappears.
---
---@param item lsp.CompletionItem
---@param done fun(item: lsp.CompletionItem)
M.resolve_item = function(item, done)
  local key = type(item.data) == "table" and item.data.obsidian_note_preview or nil
  local record = key and contexts[key] or nil
  ---@cast record obsidian.completion.docs.Record|?
  if record == nil then
    done(item)
    return
  end

  local entry = record.entry
  if type(entry) == "function" then
    item.documentation = { kind = "markdown", value = entry() }
    done(item)
    return
  end

  ---@type obsidian.resolver.NotePreviewCtx
  local ctx = {
    scope = "lsp.completion",
    note = require("obsidian.completion.targets").preview_note(entry.note),
    label = entry.label,
    anchor = entry.anchor,
    block = entry.block,
  }
  resolvers.resolve("note_preview", ctx, function(result, err)
    -- Cancellation needs no warning, and resolver errors are already logged by
    -- resolvers.resolve; only warn about an otherwise successful invalid value.
    if err == nil and result ~= nil and type(result) ~= "string" then
      log.warn "note_preview resolver returned a non-string result, using the default rendering"
    end
    item.documentation = {
      kind = "markdown",
      value = type(result) == "string" and result or resolvers.default_note_preview(ctx),
    }
    done(item)
  end)
end

return M
