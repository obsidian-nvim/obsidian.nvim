local M = {}

---Whether the `pandoc` executable is available.
---@return boolean
M.available = function()
  return vim.fn.executable "pandoc" == 1
end

---Convert a string of HTML to GitHub-flavored markdown by piping it through pandoc.
---
---@param html string
---@param callback fun(markdown: string?, err: string?)
---@return vim.SystemObj? job
M.convert_async = function(html, callback)
  if not M.available() then
    callback(nil, "pandoc is not executable")
    return
  end

  local cmd = { "pandoc", "-f", "html", "-t", "gfm-raw_html", "--wrap=none" }

  return vim.system(
    cmd,
    { stdin = html, text = true },
    vim.schedule_wrap(function(result)
      if result.code ~= 0 then
        callback(nil, ("pandoc failed (%d)"):format(result.code))
      else
        callback(result.stdout or "", nil)
      end
    end)
  )
end

return M
