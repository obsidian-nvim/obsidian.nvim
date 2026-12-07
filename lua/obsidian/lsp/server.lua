local handlers = require "obsidian.lsp.handlers"
local log = require "obsidian.log"

return function(dispatchers)
  local server = {}
  local closing = false

  local message_id = 0
  ---@type string?
  local root
  local refresh_support, refresh_pending
  local workspace_request -- Only the newest scan may publish a workspace report.

  --- Handlers receive (params, callback) and invoke callback(err, result).
  ---@param method string
  ---@param params table?
  ---@param callback fun(err: lsp.ResponseError?, result: any, id: integer)
  ---@param notify_reply_callback fun(message_id: integer)?
  ---@return boolean success
  ---@return integer? id
  server.request = function(method, params, callback, notify_reply_callback)
    message_id = message_id + 1
    local id = message_id

    --- Deliver response and bookkeeping on the main thread exactly once.
    local responded = false
    local function deliver(err, result)
      if responded then
        return
      end
      responded = true
      if workspace_request and workspace_request.id == id then
        workspace_request = nil
      end
      vim.schedule(function()
        callback(err, result, id)
        if notify_reply_callback then
          notify_reply_callback(id)
        end
      end)
    end

    local handler = handlers[method]
    if not handler then
      deliver({ code = -32601, message = "method not found: " .. method }, nil)
      return true, id
    end

    if method == "initialize" and params then
      -- workspace/diagnostic carries no root. Bind it to this connection, not
      -- the global workspace (the user may switch vaults before the request).
      local uri = vim.tbl_get(params, "workspaceFolders", 1, "uri") or params.rootUri
      root = type(uri) == "string" and vim.startswith(uri, "file:") and vim.fs.normalize(vim.uri_to_fname(uri)) or nil
      refresh_support = vim.tbl_get(params, "capabilities", "workspace", "diagnostics", "refreshSupport") == true
    elseif method == "workspace/diagnostic" and workspace_request then
      workspace_request.cancel()
    end
    ---@diagnostic disable-next-line: param-type-mismatch
    local ok, result = pcall(handler, params, deliver, dispatchers, root)
    if not ok then
      deliver({ code = -32603, message = "internal error: " .. tostring(result) }, nil)
    elseif method == "workspace/diagnostic" and type(result) == "function" and not responded then
      workspace_request = { id = id, cancel = result }
    end

    return true, id
  end

  local function schedule_refresh()
    if refresh_pending then
      return
    end
    refresh_pending = true
    vim.defer_fn(function()
      refresh_pending = false
      if not closing then
        dispatchers.server_request "workspace/diagnostic/refresh"
      end
    end, 200)
  end

  server.notify = function(method, params)
    if method == "$/cancelRequest" and workspace_request and workspace_request.id == params.id then
      workspace_request.cancel()
      return true
    end
    local handler = handlers[method]
    if not handler then
      -- Return true (server is active) so Neovim fires LspNotify for
      -- notifications like textDocument/didChange which trigger fold refresh.
      return true
    end

    ---@diagnostic disable-next-line: param-type-mismatch,assign-type-mismatch
    local ok, err = pcall(handler, params, dispatchers, root, refresh_support and schedule_refresh or nil)
    if not ok then
      log.err("[obsidian-ls] notify handler error (" .. method .. "): " .. tostring(err))
    end
    return ok
  end

  server.is_closing = function()
    return closing
  end

  server.terminate = function()
    closing = true
    if workspace_request then
      workspace_request.cancel()
    end
  end

  return server
end
