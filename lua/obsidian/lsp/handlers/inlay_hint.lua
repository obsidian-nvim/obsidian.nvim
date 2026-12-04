local vim_uri = require("obsidian.compat").uri
local completion = require "obsidian.inlay_hints.completion"
local hint_cache = require "obsidian.lsp.inlay_hint_cache"
local Range = require "obsidian.range"

---@type table<string, fun(_: any, hints: lsp.InlayHint[])[]>
local pending = {}

---@param bufnr integer
---@param changedtick integer
---@return boolean
local function buffer_changed(bufnr, changedtick)
  return not vim.api.nvim_buf_is_valid(bufnr)
    or not vim.api.nvim_buf_is_loaded(bufnr)
    or vim.api.nvim_buf_get_changedtick(bufnr) ~= changedtick
end

---@param params lsp.InlayHintParams
---@param respond fun(_: any, hints: lsp.InlayHint[])
return function(params, respond)
  local uri = params and params.textDocument and params.textDocument.uri
  local bufnr = uri and vim_uri.to_buf(uri) or 0
  local range = params and params.range or nil
  local changedtick = vim.api.nvim_buf_get_changedtick(bufnr)

  -- Declarations can change without editing this note (even outside Neovim).
  -- Cache resolver hints only, and decorate each response with current types.
  local function callback(err, hints)
    if not buffer_changed(bufnr, changedtick) then
      local requested = range and Range.from_lsp(range, "utf-8")
      for _, field in ipairs(require("obsidian.frontmatter.types").list(bufnr, requested)) do
        if field.explicit and field.type then
          hints[#hints + 1] = {
            position = { line = field.row, character = field.colon },
            label = "(" .. field.type .. ")",
            paddingLeft = true,
            kind = 1, -- InlayHintKind.Type
          }
        end
      end
    end
    respond(err, hints)
  end

  local function cached_response()
    return vim.deepcopy(hint_cache.get(uri, bufnr, range, { allow_stale = true }) or {})
  end

  local function interrupted()
    local active = completion.observe(bufnr)
    return active or buffer_changed(bufnr, changedtick)
  end

  -- Keep the last response while built-in completion is possible at the cursor.
  -- Outside completion, changedtick-aware cache entries avoid duplicate work while
  -- still allowing hints to update as the user types.
  if interrupted() then
    callback(nil, cached_response())
    return
  end

  local cached = hint_cache.get(uri, bufnr, range)
  if cached then
    callback(nil, vim.deepcopy(cached))
    return
  end

  require("obsidian.cache").when_ready(function()
    if interrupted() then
      callback(nil, cached_response())
      return
    end

    cached = hint_cache.get(uri, bufnr, range)
    if cached then
      callback(nil, vim.deepcopy(cached))
      return
    end

    local note = require("obsidian.api").current_note(bufnr)
    if not note then
      callback(nil, {})
      return
    end

    local cache_generation = require("obsidian.cache").generation()
    local Workspace = require "obsidian.workspace"
    local selected = Workspace.current()
    local pending_key = table.concat({
      tostring(selected.root),
      uri or tostring(bufnr),
      vim.inspect(range),
      tostring(changedtick),
      tostring(cache_generation),
    }, ":")
    if pending[pending_key] then
      pending[pending_key][#pending[pending_key] + 1] = callback
      return
    end
    pending[pending_key] = { callback }

    local function finish(result)
      local callbacks = pending[pending_key] or {}
      pending[pending_key] = nil
      for _, waiting_callback in ipairs(callbacks) do
        waiting_callback(nil, vim.deepcopy(result))
      end
    end

    require("obsidian.resolvers").resolve("hints", {
      bufnr = bufnr,
      note = note,
      range = range,
    }, function(hints, err)
      if interrupted() then
        finish(cached_response())
        return
      end

      cached = hint_cache.get(uri, bufnr, range)
      if cached then
        finish(cached)
        return
      end

      if cache_generation ~= require("obsidian.cache").generation() or selected ~= Workspace.current() then
        finish(cached_response())
        return
      end

      local result = err and {} or hints or {}
      hint_cache.set(uri, bufnr, range, result)
      finish(result)
    end)
  end)
end
