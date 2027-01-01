local compat = require "obsidian.compat"
local new_set, eq = MiniTest.new_set, MiniTest.expect.equality

local T = new_set()

local function load_compat(fake_vim)
  local chunk = assert(loadfile "lua/obsidian/compat.lua")
  setfenv(chunk, setmetatable({ vim = fake_vim }, { __index = getfenv() }))
  return chunk()
end

T["selects the 0.12 URI functions without loading vim.uri"] = function()
  local legacy = {
    uri_decode = function() end,
    uri_encode = function() end,
    uri_from_bufnr = function() end,
    uri_from_fname = function() end,
    uri_to_bufnr = function() end,
    uri_to_fname = function() end,
    fn = {
      has = function()
        return 0
      end,
    },
  }
  local uri = load_compat(legacy).uri
  eq(true, uri.decode == legacy.uri_decode)
  eq(true, uri.encode == legacy.uri_encode)
  eq(true, uri.from_buf == legacy.uri_from_bufnr)
  eq(true, uri.from_fname == legacy.uri_from_fname)
  eq(true, uri.to_buf == legacy.uri_to_bufnr)
  eq(true, uri.to_fname == legacy.uri_to_fname)
end

T["selects vim.uri on 0.13 without accessing deprecated functions"] = function()
  local uri = {}
  local fake_vim = setmetatable({
    uri = uri,
    fn = {
      has = function()
        return 1
      end,
    },
  }, {
    __index = function(_, key)
      error("unexpected vim field: " .. key)
    end,
  })
  eq(true, load_compat(fake_vim).uri == uri)
end

T["URI functions round-trip paths and buffers"] = function()
  local uri = compat.uri
  -- Buffer names resolve symlinked temp directories (e.g. /var on macOS), but URI encoding does not.
  local path = vim.fn.resolve(vim.fn.tempname()) .. " space #.md"
  local encoded = uri.from_fname(path)
  eq(vim.fs.normalize(path), vim.fs.normalize(uri.to_fname(encoded)))
  eq("hello / world", uri.decode(uri.encode("hello / world", "rfc2396")))

  local buf = uri.to_buf(encoded)
  eq(encoded, uri.from_buf(buf))
  vim.api.nvim_buf_delete(buf, { force = true })
end

T["query encoding keeps spaces as percent escapes"] = function()
  eq("a=hello%20world&b=x%2By%26z", compat.encode_query { b = "x+y&z", a = "hello world" })
end

T["legacy query encoding preserves decoded scalar bytes"] = function()
  local fake = setmetatable({
    fn = {
      has = function()
        return 0
      end,
    },
    tbl_keys = vim.tbl_keys,
  }, {
    __index = function(_, key)
      if key == "uri" then
        return nil
      end
      return vim[key]
    end,
  })
  local legacy = load_compat(fake)
  local values = { content = "a+b &=%26\n中\\/" }
  eq("content=a%2Bb%20%26%3D%2526%0A%E4%B8%AD%5C%2F", legacy.encode_query(values))
  eq(compat.encode_query(values), legacy.encode_query(values))
end

return T
