local vim_uri = require("obsidian.compat").uri
local actions = require("obsidian.lsp.handlers._code_action").actions

---@param title string|fun(note: obsidian.Note): string
---@param note obsidian.Note
---@return string
local function eval_title(title, note)
  if type(title) == "function" then
    return title(note)
  end
  return title
end

---@param code_actions table<string, obsidian.lsp.CodeAction>
---@param note obsidian.Note
---@param params lsp.CodeActionParams
---@return lsp.CodeAction[]
local function get_commands_by_context(code_actions, note, params)
  local out = {}
  for _, code_action in ipairs(vim.tbl_values(code_actions)) do
    local data = code_action.data
    if data.cond(note, params) then
      local title = eval_title(data.title, note)
      local command = vim.tbl_extend("force", code_action.command or {}, { title = title })
      if data.arguments then
        command.arguments = data.arguments(note, params)
      end
      out[#out + 1] = { title = title, command = command }
    end
  end
  return out
end

---@param params lsp.CodeActionParams
return function(params, handler)
  local buf = vim_uri.to_buf(params.textDocument.uri)
  local note = require("obsidian.note").from_buffer(buf)
  local res = get_commands_by_context(actions, note, params)
  handler(nil, res)
end
