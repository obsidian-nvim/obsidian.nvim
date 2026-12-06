local Document = require "obsidian.parse.document"
local refs = require "obsidian.parse.refs"
local Range = require "obsidian.range"
local M = {}

local function escaped(line, col)
  local count = 0
  while col > 0 and line:byte(col) == 92 do
    count = count + 1
    col = col - 1
  end
  return count % 2 == 1
end

--- Visit complete references in Markdown prose, never examples or literal brackets.
---@param doc obsidian.parse.Document
---@param visit fun(ref: obsidian.parse.Ref, line: string)
function M.each_ref(doc, visit)
  for i = doc:body_start_row() + 1, #doc.lines do
    local line = doc.lines[i]
    if line:find("[", 1, true) then
      for _, ref in ipairs(refs.extract(line, { lexical = true, row = i - 1 })) do
        -- The lightweight link parser doesn't separate Markdown titles or
        -- handle balanced parentheses. Don't label a valid destination broken.
        local dest = ref.kind == "markdown" and ref.raw:match "%]%((.*)%)$" or nil
        if
          not (dest and (dest:find "[%s(<]" or dest:find("\\", 1, true)))
          and not escaped(line, ref.range.start_col)
          and not doc:intersects(ref.range, Document.BODY_EXCLUSIONS)
        then
          visit(ref, line)
        end
      end
    end
  end
end

local bad_id_message =
  "Block IDs can contain only ASCII letters, digits and hyphens. Rename the ID and update its block links."

---@type obsidian.diagnostics.Rule
M.invalid_block_id = function(ctx, report)
  -- Only unambiguous ID-like suffixes (not an equation, escaped caret or
  -- prose ending with punctuation). Check references even across notes: the
  -- spelling is invalid independently of whether the file exists.
  for i = ctx.document:body_start_row() + 1, #ctx.document.lines do
    local line = ctx.document.lines[i]
    local start, stop, id = line:find "%^([%w_%-\128-\255]+)%s*$"
    ---@cast start integer?
    if start and stop and (start == 1 or line:sub(start - 1, start - 1):match "%s") and id:find "[^A-Za-z0-9-]" then
      local range = Range.new(i - 1, start - 1, i - 1, start + #id)
      if not ctx.document:intersects(range, Document.BODY_EXCLUSIONS) then
        report(range, bad_id_message)
      end
    end
  end
  M.each_ref(ctx.document, function(ref)
    if ref.block and vim.uri_decode(ref.block):find "[^A-Za-z0-9-]" then
      report(ref.range, bad_id_message)
    end
  end)
end

---@type obsidian.diagnostics.Rule
M.local_fragment = function(ctx, report)
  local note
  M.each_ref(ctx.document, function(ref)
    if ref.target ~= "" or not (ref.anchor or ref.block) then
      return
    end
    local fragment = ref.block or ref.anchor or ""
    -- `[[## heading]]` is a vault search, not a link within this document.
    if vim.trim(fragment) == "" or fragment:sub(1, 1) == "#" then
      return
    end
    fragment = vim.uri_decode(fragment)
    if ref.block and fragment:find "[^A-Za-z0-9-]" then
      return -- invalid_block_id owns this span.
    end
    note = note
      or require("obsidian.note").from_lines(ctx.document.lines, nil, {
        document = ctx.document,
        max_lines = #ctx.document.lines,
        collect_anchor_links = true,
        collect_blocks = true,
      })
    if ref.block and note:resolve_block(fragment) or ref.anchor and note:resolve_anchor_link(fragment) then
      return
    end
    local start = ref.raw:find("#", ref.kind == "wiki" and 1 or (ref.raw:find("](", 1, true) or 0) + 2, true)
    if start then
      local col = ref.range.start_col + start - 1
      local length = ref.block and #ref.block + 2 or #(ref.anchor or "") + 1
      report(
        Range.new(ref.range.start_row, col, ref.range.end_row, col + length),
        ("No %s '%s' found in this note. Update the fragment or add the missing %s."):format(
          ref.block and "block ID" or "heading",
          fragment,
          ref.block and "ID" or "heading"
        )
      )
    end
  end)
end

-- Opt-in: authors frequently insert references before writing the definition.
---@type obsidian.diagnostics.Rule
M.undefined_footnote = function(ctx, report)
  local defs = {}
  for _, def in ipairs(require("obsidian.footnotes").definitions(ctx.bufnr)) do
    defs[def.id] = true
  end
  M.each_ref(ctx.document, function(ref, line)
    if ref.kind == "footnote" and not defs[ref.target] and not line:sub(ref.range.end_col + 1):match "^[:(%[]" then
      report(
        ref.range,
        ("No definition for [^%s] in this note. Add '[^%s]: …' or correct the reference."):format(
          ref.target,
          ref.target
        )
      )
    end
  end)
end

--- Check only tag-shaped tokens; don't infer that punctuation after a tag, or
--- the word after `#two words`, was meant to be part of the tag. Exclude links
--- (including their labels), code, comments, frontmatter and escaped hashes.
---@param doc obsidian.parse.Document
---@param numeric boolean
---@param report obsidian.diagnostics.Report
function M.inline_tags(doc, numeric, report)
  for i = doc:body_start_row() + 1, #doc.lines do
    local line = doc.lines[i]
    if line:find("#", 1, true) then
      local links
      local offset = 1
      while true do
        local start, finish, tag = line:find("#([%w_/%-\128-\255]+)", offset)
        if not start or not finish or not tag then
          break
        end
        offset = finish + 1
        if (start == 1 or line:sub(start - 1, start - 1):match "%s") and (numeric == (tag:match "^%d+$" ~= nil)) then
          local reason = require("obsidian.diagnostics.properties").tag_problem(tag)
          if reason then
            local range = Range.new(i - 1, start - 1, i - 1, finish)
            if not doc:intersects(range, Document.BODY_EXCLUSIONS) then
              links = links or refs.extract(line, { row = i - 1, lexical = true })
              local in_ref = false
              for _, ref in ipairs(links) do
                if ref.range.start_col <= range.start_col and range.start_col < ref.range.end_col then
                  in_ref = true
                  break
                end
              end
              if not in_ref then
                report(range, reason)
              end
            end
          end
        end
      end
    end
  end
end

return M
