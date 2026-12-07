local vim_uri = require("obsidian.compat").uri
local Ref = require "obsidian.completion.sources.refs"
local Unresolved = require "obsidian.completion.sources.unresolved"
local Tag = require "obsidian.completion.sources.tags"
local NewNote = require "obsidian.completion.sources.new"
local Footnote = require "obsidian.completion.sources.footnotes"
local docs = require "obsidian.completion.docs"
local Link = require "obsidian.link"
local Section = require "obsidian.section"

---@class obsidian.completion.Request
---@field bufnr integer
---@field cursor_after_line string
---@field cursor_before_line string
---@field line integer 0-indexed line number
---@field character integer 0-indexed byte offset into the line (utf-8)

---@param params lsp.CompletionParams
---@return obsidian.completion.Request
local function build_request(params)
  local uri = params.textDocument.uri
  local bufnr = vim_uri.to_buf(uri)

  -- LSP position is 0-indexed line, 0-indexed character
  local line = params.position.line
  local character = params.position.character

  -- Fetch the full line text from the buffer.
  local lines = vim.api.nvim_buf_get_lines(bufnr, line, line + 1, false)
  local line_text = lines[1] or ""

  local cursor_before_line = line_text:sub(1, character)
  local cursor_after_line = line_text:sub(character + 1)

  return {
    bufnr = bufnr,
    cursor_before_line = cursor_before_line,
    cursor_after_line = cursor_after_line,
    line = line,
    character = character,
  }
end

--- Merge two LSP CompletionList tables.
---@param a lsp.CompletionList
---@param b lsp.CompletionList
---@return lsp.CompletionList
local function merge_results(a, b)
  local items = {}
  for _, item in ipairs(a.items or {}) do
    items[#items + 1] = item
  end
  for _, item in ipairs(b.items or {}) do
    items[#items + 1] = item
  end
  return {
    isIncomplete = a.isIncomplete or b.isIncomplete,
    items = items,
  }
end

--- Stable-partition items so "create new note" items (produced by the new-note source,
--- identified by their obsidian.write_note command) always sort after every other item,
--- regardless of which source resolved first. Relative order within each group is preserved.
---@param items lsp.CompletionItem[]
---@return lsp.CompletionItem[]
local function partition_create_last(items)
  local rest, create = {}, {}
  for _, item in ipairs(items) do
    if item.command and item.command.command == "obsidian.write_note" then
      create[#create + 1] = item
    else
      rest[#rest + 1] = item
    end
  end
  for _, item in ipairs(create) do
    rest[#rest + 1] = item
  end
  return rest
end

---@param items lsp.CompletionItem[]
local function escape_table_pipes(items)
  for _, item in ipairs(items) do
    if item.textEdit then
      item.textEdit.newText = Link._prepare_text(item.textEdit.newText, true)
    end
    if item.command and item.command.command == "obsidian.block_reference_new" then
      local args = (item.command.arguments and item.command.arguments[1]) --[[@as obsidian.lsp.BlockReferenceArgs?]]
      if args then
        args.source_text = Link._prepare_text(args.source_text, true)
      end
    end
  end
end

---@param params lsp.CompletionParams
---@param callback fun(err: any, result: lsp.CompletionList)
return function(params, callback, _)
  docs.begin_request()

  local request = build_request(params)

  local sources = { Ref, Unresolved, Tag, Footnote }
  if Obsidian.opts.completion.create_new then
    sources[#sources + 1] = NewNote
  end
  -- Count all sources before starting any: an inapplicable source replies synchronously.
  local pending = #sources
  local merged = { isIncomplete = true, items = {} }

  local function on_source_done(result)
    if result and result.items then
      merged = merge_results(merged, result)
    end
    pending = pending - 1
    if pending == 0 then
      merged.items = partition_create_last(merged.items)
      if Section._is_table_row(vim.api.nvim_buf_get_lines(request.bufnr, 0, -1, false), request.line) then
        escape_table_pipes(merged.items)
      end
      callback(nil, merged)
    end
  end

  for _, source in ipairs(sources) do
    source.process_completion(on_source_done, request)
  end
end
