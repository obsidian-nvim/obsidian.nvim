local Range = require "obsidian.range"

local M = {}

---@type obsidian.diagnostics.Rule
M.duplicate_block_id = function(ctx, report)
  local first = {}
  for _, def in ipairs(require("obsidian.block").definitions(ctx.document)) do
    local col = def.start_col - 1 -- Include the caret in the reported span.
    -- Navigation also recognizes inline suffixes. Only warn on explicit IDs,
    -- not on prose like x^2 or an escaped caret.
    if col == 0 or ctx.document.lines[def.row + 1]:sub(col, col):match "%s" then
      if first[def.id] then
        report(
          Range.new(def.row, col, def.row, def.end_col),
          ("Block ID ^%s also appears on line %d. Use a distinct ID so block links can select this block."):format(
            def.id,
            first[def.id]
          )
        )
      else
        first[def.id] = def.row + 1
      end
    end
  end
end

---@type obsidian.diagnostics.Rule
M.duplicate_footnote = function(ctx, report)
  local first = {}
  for _, def in ipairs(require("obsidian.footnotes").definitions(ctx.bufnr)) do
    if first[def.id] then
      report(
        Range.new(def.lnum - 1, 0, def.lnum - 1, #def.id + 3),
        ("Footnote [^%s] is already defined on line %d. Merge the definitions or give one a new label and update its references."):format(
          def.id,
          first[def.id]
        )
      )
    else
      first[def.id] = def.lnum
    end
  end
end

local properties = require "obsidian.diagnostics.properties"
local references = require "obsidian.diagnostics.references"
M.duplicate_property = properties.rule "duplicate_property"
M.deprecated_property = properties.rule "deprecated_property"
M.property_list = properties.rule "property_list"
M.unquoted_property_link = properties.rule "unquoted_property_link"
M.local_fragment = references.local_fragment
M.invalid_block_id = references.invalid_block_id
M.undefined_footnote = references.undefined_footnote

local tag_properties = properties.rule "malformed_tag"
---@type obsidian.diagnostics.Rule
M.malformed_tag = function(ctx, report)
  tag_properties(ctx, report)
  references.inline_tags(ctx.document, false, report)
end

---@type obsidian.diagnostics.Rule
M.numeric_inline_tag = function(ctx, report)
  references.inline_tags(ctx.document, true, report)
end

---@type obsidian.diagnostics.Rule
M.unclosed_frontmatter = function(ctx, report)
  local fm = ctx.document.frontmatter
  if fm and fm.termination == "eof" and fm.opener_range then
    -- An opening horizontal rule alone is ordinary Markdown. Require evidence
    -- of properties rather than flagging every note beginning with a divider.
    for i = 2, #ctx.document.lines do
      local line = ctx.document.lines[i]
      if not line:match "^%s*$" and not line:match "^%s*#" then
        if line:match "^[%w_-]+:%s" or line:match "^[%w_-]+:$" then
          report(
            fm.opener_range,
            "These properties have no closing delimiter. Add a line containing --- before the note body."
          )
        end
        break
      end
    end
  end
end

---@type obsidian.diagnostics.Rule
M.unclosed_comment = function(ctx, report)
  for _, region in ipairs(ctx.document.regions) do
    if region.kind == "obsidian_comment" and region.termination == "eof" and region.opener_range then
      -- The app documents a block comment at the beginning of a line. Don't
      -- diagnose percent signs in a sentence or an unfinished inline comment.
      if region.opener_range.start_col == 0 then
        report(
          region.opener_range,
          "This block comment has no closing %%. Reading view hides the rest of the note; add %% where the comment should end."
        )
      end
    end
  end
end

return M
