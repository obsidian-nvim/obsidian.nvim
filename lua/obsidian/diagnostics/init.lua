local Range = require "obsidian.range"
local M = {}

---@class obsidian.diagnostics.Context
---@field bufnr integer
---@field document obsidian.parse.Document Read-only snapshot of the requested buffer.

---@alias obsidian.diagnostics.Report fun(range: obsidian.Range, message: string, severity?: lsp.DiagnosticSeverity)
---@alias obsidian.diagnostics.Rule fun(ctx: obsidian.diagnostics.Context, report: obsidian.diagnostics.Report)

---@param bufnr integer
---@param rules table<string, obsidian.diagnostics.Rule|false>
---@return lsp.Diagnostic[]
M.collect = function(bufnr, rules)
  local items = {}
  ---@type obsidian.diagnostics.Context?
  local ctx
  local codes = vim.tbl_keys(rules)
  table.sort(codes)
  for _, code in ipairs(codes) do
    local rule = rules[code]
    if rule then
      ctx = ctx or { bufnr = bufnr, document = require("obsidian.document").get(bufnr) }
      local lines = ctx.document.lines
      local pending = {}
      ---@type obsidian.diagnostics.Report
      local report = function(range, message, severity)
        assert(type(message) == "string" and message ~= "", "expected a diagnostic message")
        assert(not severity or (severity >= 1 and severity <= 4 and severity % 1 == 0), "invalid diagnostic severity")
        range = Range.new(range.start_row, range.start_col, range.end_row, range.end_col)
        assert(lines[range.start_row + 1] and range.start_col <= #lines[range.start_row + 1], "invalid range start")
        assert(lines[range.end_row + 1] and range.end_col <= #lines[range.end_row + 1], "invalid range end")
        pending[#pending + 1] = {
          range = Range.to_lsp(range, "utf-8", lines),
          source = "obsidian-ls",
          code = code,
          message = message,
          severity = severity or vim.lsp.protocol.DiagnosticSeverity.Warning,
        }
      end
      local ok, err = pcall(rule, ctx, report)
      if ok then
        vim.list_extend(items, pending)
      else
        require("obsidian.log").warn_once("Diagnostic rule %s failed: %s", code, tostring(err))
      end
    end
  end
  return items
end

return M
