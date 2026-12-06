local M = {}

-- All property rules inspect the same parse, even when several are enabled.
-- Weak keys tie its lifetime to the parsed snapshot (unsaved edits replace it).
local cache = setmetatable({}, { __mode = "k" })
local legacy = { tag = "tags", alias = "aliases", cssclass = "cssclasses" }
local lists = { tags = true, aliases = true, cssclasses = true }

---@param name string
---@return string?
M.tag_problem = function(name)
  if name == "" or name:match "^%d+$" then
    return "Tags need at least one non-numeric character; add a letter or prefix."
  elseif name:match "[^%w_/%-\128-\255]" then
    return "Spaces and ASCII punctuation other than _, - and / cannot be part of a tag. Rename it or split it into list items."
  elseif name:sub(1, 1) == "/" or name:sub(-1) == "/" or name:find("//", 1, true) then
    return "This nested tag has an empty level. Add a name between separators or remove the extra slash."
  end
end

---@param doc obsidian.parse.Document
local function inspect(doc)
  if cache[doc] then
    return cache[doc]
  end
  local findings = {}
  cache[doc] = findings
  local fm = doc.frontmatter
  if not fm or fm.termination ~= "delimiter" or not fm.body_range then
    return findings
  end
  local function add(code, span, message)
    findings[code] = findings[code] or {}
    table.insert(findings[code], { range = span, message = message })
  end
  local first = {}
  local lines = vim.list_slice(doc.lines, fm.body_range.start_row + 1, fm.body_range.end_row)
  local ok, _, _, elements = pcall(require("obsidian.yaml.parser").loads, lines, {
    base_row = fm.body_range.start_row,
    inspect_property = function(key, range, value)
      if first[key] then
        add(
          "duplicate_property",
          range,
          ("Property '%s' is already defined on line %d. Merge the values under one key."):format(key, first[key])
        )
      end
      first[key] = first[key] or range.start_row + 1
      if legacy[key] then
        add(
          "deprecated_property",
          range,
          ("Obsidian no longer uses '%s' as a default property. Use '%s' for that behavior."):format(key, legacy[key])
        )
      end
      if lists[key] and value ~= vim.NIL and not (type(value) == "table" and vim.islist(value)) then
        local tail = assert(doc.lines[range.end_row + 1], "property row missing")
          :sub(range.end_col + 1)
          :match "^%s*:%s*(.*)" or ""
        -- Don't guess at a YAML alias, explicit type, or flow list that our
        -- lightweight reader treats as a string (e.g. a list of wikilinks).
        if not tail:match "^[*&!%[]" then
          add(
            "property_list",
            range,
            ("Obsidian expects '%s' to be a list. Use [value] or one '- value' per line."):format(key)
          )
        end
      end
    end,
  })
  -- This YAML reader deliberately implements a subset. A parse failure is not
  -- evidence of invalid Obsidian YAML; leave the document to a YAML linter.
  if not ok then
    cache[doc] = {}
    return cache[doc]
  end
  for _, el in ipairs(elements) do
    local range = el.range
    if range.start_row == range.end_row then
      local line = assert(doc.lines[range.start_row + 1], "scalar row missing")
      local raw = line:sub(range.start_col + 1, range.end_col)
      if raw:match "^%[%[[^%]]+%]%]$" then
        add(
          "unquoted_property_link",
          range,
          'Quote the wikilink, e.g. "[[Note]]". YAML reads unquoted square brackets as a list, not link text.'
        )
      elseif el.path[1] == "tags" and #el.path == 2 and type(el.path[2]) == "number" then
        if raw:match "^#%S+$" then
          -- The plugin's YAML reader accepts #tags as an extension; portable
          -- Obsidian properties need actual values, not YAML comments.
          add("malformed_tag", range, "YAML treats this as a comment. Remove the leading # to store the tag.")
        elseif type(el.value) == "boolean" then
          add("malformed_tag", range, "YAML reads this as a boolean. Quote it to use the word as a tag.")
        elseif raw ~= "" and not raw:match "^[*&!|>%[{]" and not (raw:sub(1, 1) == '"' and raw:find("\\", 1, true)) then
          -- Use the spelling, not tonumber: 1e3 is a legal tag with a letter.
          local name = type(el.value) == "string" and el.value or raw
          local reason = M.tag_problem((name:gsub("^#", "")))
          if reason then
            add("malformed_tag", range, reason)
          end
        end
      end
    end
  end
  return findings
end

---@param code string
---@return obsidian.diagnostics.Rule
M.rule = function(code)
  return function(ctx, report)
    for _, finding in ipairs(inspect(ctx.document)[code] or {}) do
      report(finding.range, finding.message)
    end
  end
end

return M
