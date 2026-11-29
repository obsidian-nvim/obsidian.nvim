local M = {}

---@class obsidian.http.FetchOpts
---@field timeout integer? timeout in seconds
---@field headers string[]?
---@field args string[]? extra curl args

---@param url string
---@param opts obsidian.http.FetchOpts|?
---@param callback fun(body:string?, err:string?, code:integer?)
---@return vim.SystemObj? job
M.fetch_async = function(url, opts, callback)
  if vim.fn.executable "curl" ~= 1 then
    callback(nil, "curl is not executable")
    return
  end
  opts = opts or {}

  local cmd = { "curl", "-fsL", "--compressed", "-m", tostring(opts.timeout or 15) }

  for _, header in ipairs(opts.headers or {}) do
    table.insert(cmd, "-H")
    table.insert(cmd, header)
  end

  for _, arg in ipairs(opts.args or {}) do
    table.insert(cmd, arg)
  end

  vim.list_extend(cmd, { "--", url })

  return vim.system(
    cmd,
    { text = true },
    vim.schedule_wrap(function(result)
      local body = result.stdout
      if result.code ~= 0 or not body or body == "" then
        callback(nil, ("curl failed (%d)"):format(result.code), result.code)
      else
        callback(body, nil, result.code)
      end
    end)
  )
end

return M
