local M = require "obsidian.util.fs"
local new_set, eq = MiniTest.new_set, MiniTest.expect.equality

local T = new_set()

T["relpath"] = function()
  eq(M.relpath("/a", "/a/b"), "b")
  eq(M.relpath("/a/b/", "/a/d/e"), "../d/e")
  eq(M.relpath("/a/b/c", "/a"), "../..")
  eq(M.relpath("/a/b/c", "/a/d/e"), "../../d/e")
end

T["is_subpath"] = function()
  eq(true, M.is_subpath("/a/b", "/a"))
  eq(true, M.is_subpath("/a", "/a/"))
  eq(false, M.is_subpath("/ab", "/a"))
  eq(false, M.is_subpath("/a/../b", "/a"))
  eq(true, M.is_subpath("./a/b", "./a"))
end

return T
