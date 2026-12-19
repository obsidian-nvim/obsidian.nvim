local refs = require "obsidian.completion.refs"
local fs_util = require "obsidian.util.fs"
local Workspace = require "obsidian.workspace"

local M = {}

---@param callback fun(resp: lsp.CompletionList)
---@param request obsidian.completion.Request
function M.process_completion(callback, request)
  local ok, term, start, stop = refs.can_complete(request)
  if not ok or not term or #term < Obsidian.opts.completion.min_chars or term:find "[#^|]" then
    callback { isIncomplete = true, items = {} }
    return
  end

  ---@cast start -nil
  ---@cast stop -nil
  local source = vim.api.nvim_buf_get_name(request.bufnr)
  local root = Workspace.dir(source)
  local range = {
    start = { line = request.line, character = start },
    ["end"] = { line = request.line, character = stop },
  }
  require("obsidian.search.unresolved_index").get(root, function(view)
    local items = {}
    for _, missing in ipairs(view.unresolved) do
      local first = missing.references[1]
      -- A link being typed between auto-paired brackets isn't itself a suggestion.
      local only_self = first
        and #missing.references == 1
        and first.filename == source
        and first.lnum == request.line + 1
        and first.col == start + (vim.startswith(first.raw, "!") and 0 or 1)
      if not missing.attachment and not only_self then
        local target = missing.target
        if missing.relative_path then
          target = assert(fs_util.relpath(vim.fs.dirname(source), missing.relative_path))
          if not vim.startswith(target, "../") then
            target = "./" .. target
          end
        end
        -- Preserve the unresolved destination, not the filename note_id_func might
        -- generate if the user eventually chooses to create it.
        local style = Obsidian.opts.link.style
        local text
        if style == "wiki" then
          local escaped = target:gsub("[%[%]|%%]", function(char)
            return ("%%%02X"):format(char:byte())
          end)
          text = "[[" .. escaped .. "]]"
        elseif style == "markdown" then
          text = require("obsidian.builtin").markdown_link {
            path = target:gsub("%%", "%%25"),
            label = missing.text:gsub("([\\%[%]])", "\\%1"),
          }
        elseif type(style) == "function" then
          text = style { path = target, label = missing.text }
        else
          error "unknown link style"
        end
        items[#items + 1] = {
          label = text,
          detail = "Unresolved link",
          filterText = refs.get_filter_text(target),
          sortText = target,
          kind = vim.lsp.protocol.CompletionItemKind.Reference,
          textEdit = { newText = text, range = range },
        }
      end
    end
    callback { isIncomplete = true, items = items }
  end)
end

return M
