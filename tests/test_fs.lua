local new_set, eq, has_error = MiniTest.new_set, MiniTest.expect.equality, MiniTest.expect.error
local h = dofile "tests/helpers.lua"
local fs = require "obsidian.fs"
local search = require "obsidian.search"

local T = h.temp_vault

local function with_open_failure(failure, run)
  local real_open = io.open
  local close_called = false
  rawset(io, "open", function(path, mode)
    local file, err = real_open(path, mode)
    if not file then
      return nil, err
    end

    return {
      write = function(_, contents)
        if failure == "write" then
          return nil, "injected write failure"
        end
        return file:write(contents)
      end,
      close = function()
        close_called = true
        local ok, close_err = file:close()
        if failure == "close" and ok then
          return nil, "injected close failure"
        end
        return ok, close_err
      end,
    }
  end)

  local ok, err = xpcall(run, debug.traceback)
  rawset(io, "open", real_open)
  if not ok then
    error(err, 0)
  end
  return close_called
end

T["relpath"] = function()
  eq(".", fs.relpath("/a", "/a/"))
  eq("b", fs.relpath("/a", "/a/b"))
  eq("../d/e", fs.relpath("/a/b/", "/a/d/e"))
  eq("../..", fs.relpath("/a/b/c", "/a"))
  eq("../../d/e", fs.relpath("/a/b/c", "/a/d/e"))
end

T["read_file preserves exact bytes"] = function()
  local path = vim.fn.tempname()
  local bytes = "\239\187\191first\0line\r\n\nlast"
  fs.write_file(path, bytes)
  eq(bytes, fs.read_file(path))
  vim.fn.delete(path)
end

T["read_lines"] = new_set {
  parametrize = {
    { "\239\187\191first\0line\r\n\nlast", { "\239\187\191first\0line", "", "last" }, false },
    { "first\r\n\r\nlast\n", { "first", "", "last" }, true },
    { "first\r\nlast", { "first" }, true, 1 },
    { "first\n", {}, false, 0 },
    { "", {}, false },
  },
}

T["read_lines"]["normalizes line endings and respects the line limit"] = function(bytes, expected, eol, max_lines)
  local path = vim.fn.tempname()
  fs.write_file(path, bytes)
  local lines, err, endofline = fs.read_lines(path, max_lines)
  vim.fn.delete(path)
  eq(nil, err)
  eq(expected, lines)
  eq(eol, endofline)
end

T["read_lines joins lines across chunk boundaries"] = function()
  local path = vim.fn.tempname()
  local first = string.rep("a", 8191)
  local last = string.rep("b\0", 8192)
  fs.write_file(path, first .. "\r\n" .. last)
  local lines, err, endofline = fs.read_lines(path)
  vim.fn.delete(path)
  eq(nil, err)
  eq({ first, last }, lines)
  eq(false, endofline)
end

T["readers return an error for a missing file"] = function()
  local path = vim.fn.tempname()
  for _, read in ipairs { fs.read_file, fs.read_lines } do
    local contents, err = read(path)
    eq(nil, contents)
    eq("string", type(err))
  end
end

T["write_file"] = new_set {
  parametrize = {
    { "first\nsecond\n" },
    { "first\r\nsecond\r\n" },
    { "no trailing newline" },
  },
}

T["write_file"]["preserves exact bytes without newline translation"] = function(contents)
  local path = vim.fn.tempname()
  fs.write_file(path, contents)
  local file = assert(io.open(path, "rb"), "written file must be readable")
  local actual = file:read "*a"
  file:close()
  vim.fn.delete(path)
  eq(contents, actual)
end

T["write_file"]["propagates write failures and closes the file"] = function(contents)
  local path = vim.fn.tempname()
  local close_called = with_open_failure("write", function()
    has_error(function()
      fs.write_file(path, contents)
    end, "injected write failure")
  end)
  eq(true, close_called)
  vim.fn.delete(path)
end

T["write_file"]["propagates buffered close failures"] = function(contents)
  local path = vim.fn.tempname()
  with_open_failure("close", function()
    has_error(function()
      fs.write_file(path, contents)
    end, "injected close failure")
  end)
  vim.fn.delete(path)
end

T["atomic_write"] = new_set()

T["atomic_write"]["replaces the destination"] = function()
  local path = vim.fn.tempname()
  fs.atomic_write(path, "first")
  eq({ "first" }, vim.fn.readfile(path))
  fs.atomic_write(path, "second")
  eq({ "second" }, vim.fn.readfile(path))
  eq(0, vim.fn.filereadable(path .. ".tmp"))
  vim.fn.delete(path)
end

T["atomic_write"]["does not replace the destination after write or close failure"] = function()
  for _, failure in ipairs { "write", "close" } do
    local path = vim.fn.tempname()
    fs.write_file(path, "original")

    with_open_failure(failure, function()
      has_error(function()
        fs.atomic_write(path, "replacement")
      end, "injected " .. failure .. " failure")
    end)

    eq({ "original" }, vim.fn.readfile(path))
    eq(0, vim.fn.filereadable(path .. ".tmp"))
    vim.fn.delete(path)
  end
end

T["ignore gitignore"] = function()
  local gitignore = {
    "ignore/",
    "c.md",
  }
  local dir = Obsidian.dir

  -- TODO: helper.mock_vault_contents
  local ignore_dir = dir / "ignore"
  local a = tostring(dir / "a.md")
  local b = tostring(ignore_dir / "b.md")
  local c = tostring(dir / "c.md")
  local ignore_file = tostring(dir / ".gitignore")
  ignore_dir:mkdir()
  vim.fn.writefile({}, a)
  vim.fn.writefile({}, b)
  vim.fn.writefile({}, c)
  vim.fn.writefile(gitignore, ignore_file)

  local result = {}
  for path in fs.dir(dir) do
    result[#result + 1] = path
  end
  eq(#result, 1)
  eq(result[1], tostring(a))
end

T["ignore dot files"] = function()
  local dir = Obsidian.dir

  local a = tostring(dir / "a.md")
  local b = tostring(dir / ".b.md")
  vim.fn.writefile({}, a)
  vim.fn.writefile({}, b)

  local result = {}
  for path in fs.dir(dir) do
    result[#result + 1] = path
  end
  eq(#result, 1)
  eq(result[1], tostring(a))
end

T["find_files applies nested gitignore rules and negations"] = function()
  local dir = Obsidian.dir
  local nested = dir / "nested"
  nested:mkdir()

  local ignored = tostring(nested / "ignored.md")
  local local_ignored = tostring(nested / "local.md")
  local kept = tostring(nested / "keep.md")
  vim.fn.writefile({ "nested/*.md" }, tostring(dir / ".gitignore"))
  vim.fn.writefile({ "!keep.md", "local.md" }, tostring(nested / ".gitignore"))
  vim.fn.writefile({}, ignored)
  vim.fn.writefile({}, local_ignored)
  vim.fn.writefile({}, kept)

  eq(fs.find_files(dir), { kept })
end

T["find_files supports hidden files, predicates, pruning, and stable sorting"] = function()
  local dir = Obsidian.dir
  local nested = dir / "nested"
  local pruned = dir / "pruned"
  nested:mkdir()
  pruned:mkdir()

  local a = tostring(dir / "a.md")
  local b = tostring(nested / "b.md")
  local hidden = tostring(dir / ".hidden.md")
  vim.fn.writefile({}, a)
  vim.fn.writefile({}, b)
  vim.fn.writefile({}, hidden)
  vim.fn.writefile({}, tostring(dir / "other.txt"))
  vim.fn.writefile({}, tostring(pruned / "ignored.md"))

  local opts = {
    hidden = true,
    prune = function(path)
      return path == tostring(pruned)
    end,
    predicate = function(path)
      return vim.endswith(path, ".md")
    end,
  }
  eq(fs.find_files(dir, opts), { hidden, a, b })
end

T["find_files resolves relative vault roots and applies configured ignores"] = function()
  local dir = Obsidian.dir
  local kept = tostring(dir / "kept.md")
  local ignored = tostring(dir / "ignored.md")
  vim.fn.writefile({}, kept)
  vim.fn.writefile({}, ignored)
  Obsidian.opts.file = { ignore_filters = { "ignored.md" } }
  require("obsidian.ignore").clear_cache()

  local previous_cwd = assert(vim.uv.cwd())
  local ok, result = pcall(function()
    assert(vim.uv.chdir(tostring(dir)))
    return fs.find_files "."
  end)
  assert(vim.uv.chdir(previous_cwd))
  if not ok then
    error(result)
  end

  eq(result, { kept })
end

T["walk can enumerate directories with a depth limit"] = function()
  local dir = Obsidian.dir
  local one = dir / "one"
  local two = one / "two"
  one:mkdir()
  two:mkdir()

  local result = {}
  for path, kind in fs.walk(dir, { type = "directory", depth = 1 }) do
    eq(kind, "directory")
    result[#result + 1] = path
  end

  eq(vim.tbl_contains(result, tostring(one)), true)
  eq(vim.tbl_contains(result, tostring(two)), false)
end

T["walk and note search use the selection unless given an explicit source root"] = function()
  local Workspace = require "obsidian.workspace"
  local outer = Workspace.current().root
  local inner = outer / "inner"
  inner:mkdir()
  h.write("# Needle", outer / "outside.md")
  h.write("# Needle", inner / "visible.md")
  h.write("# Needle", inner / "skip.md")
  table.insert(
    Workspace.list(),
    Workspace.new {
      path = inner,
      strict = true,
      overrides = { file = { ignore_filters = { "skip.md" } } },
    }
  )
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_name(buf, tostring(inner / "source.md"))
  vim.api.nvim_buf_call(buf, function()
    vim.b.obsidian_buffer = true
    eq(true, vim.tbl_contains(fs.find_files(), tostring(outer / "outside.md")))
    local outside = search.find_notes("outside", {})
    eq(tostring(outer / "outside.md"), tostring(outside[1].path))
    local source = Workspace.dir(vim.api.nvim_buf_get_name(buf))
    eq({ tostring(inner / "visible.md") }, fs.find_files(source))
    local notes = search.find_notes("Needle", { dir = source })
    eq(1, #notes)
    eq(tostring(inner / "visible.md"), tostring(notes[1].path))
    eq(true, outer == Workspace.current().root)
  end)
  vim.api.nvim_buf_delete(buf, { force = true })
end

T["find_async filesystem fallback matches literal filenames"] = function()
  local dir = Obsidian.dir
  local markdown = tostring(dir / "literal-{query}.md")
  local text = tostring(dir / "literal-{query}.txt")
  vim.fn.writefile({}, markdown)
  vim.fn.writefile({}, text)

  local result = {}
  local exit_code
  local original_has_ripgrep = search._has_ripgrep
  search._has_ripgrep = function()
    return false
  end
  search.find_async(dir, "{query}", {}, function(path)
    result[#result + 1] = path
  end, function(code)
    exit_code = code
  end)
  search._has_ripgrep = original_has_ripgrep

  vim.wait(1000, function()
    return exit_code ~= nil
  end)
  eq(result, { markdown })
  eq(exit_code, 0)
end

T["find_async applies ignore filters from the searched workspace"] = function()
  local Path = require "obsidian.path"
  local other = Path.temp { suffix = "-obsidian-other" }
  other:mkdir { parents = true }
  other = other:resolve { strict = true }
  local kept = tostring(other / "ignored-by-active.md")
  local ignored = tostring(other / "ignored-by-other.md")
  vim.fn.writefile({}, kept)
  vim.fn.writefile({}, ignored)
  Obsidian.opts.file.ignore_filters = { "ignored-by-active.md" }
  Obsidian.workspaces[#Obsidian.workspaces + 1] = require("obsidian.workspace").new {
    name = "other",
    path = other,
    strict = true,
    overrides = { file = { ignore_filters = { "ignored-by-other.md" } } },
  }

  local result = {}
  local exit_code
  local original_has_ripgrep = search._has_ripgrep
  search._has_ripgrep = function()
    return false
  end
  search.find_async(other, nil, {}, function(path)
    result[#result + 1] = path
  end, function(code)
    exit_code = code
  end)
  search._has_ripgrep = original_has_ripgrep

  vim.wait(1000, function()
    return exit_code ~= nil
  end)
  eq(result, { kept })
  eq(exit_code, 0)
  vim.fn.delete(tostring(other), "rf")
end

T["find_async uses ripgrep when it is available"] = function()
  local dir = Obsidian.dir
  local markdown = tostring(dir / "fast.md")
  vim.fn.writefile({}, markdown)

  local original_has_ripgrep = search._has_ripgrep
  local original_system = vim.system
  local command
  search._has_ripgrep = function()
    return true
  end
  vim.system = function(cmd, _, callback)
    command = cmd
    vim.schedule(function()
      callback { code = 0, stdout = markdown .. "\n", stderr = "" }
    end)
    return {
      kill = function() end,
    }
  end

  local result = {}
  local exit_code
  search.find_async(dir, nil, {}, function(path)
    result[#result + 1] = path
  end, function(code)
    exit_code = code
  end)

  search._has_ripgrep = original_has_ripgrep
  vim.system = original_system
  vim.wait(1000, function()
    return exit_code ~= nil
  end)

  eq(command[1], "rg")
  eq(result, { markdown })
  eq(exit_code, 0)
end

T["find_async falls back when ripgrep execution fails"] = function()
  local dir = Obsidian.dir
  local markdown = tostring(dir / "fallback.md")
  vim.fn.writefile({}, markdown)

  local original_has_ripgrep = search._has_ripgrep
  local original_system = vim.system
  search._has_ripgrep = function()
    return true
  end
  vim.system = function(_, _, callback)
    vim.schedule(function()
      callback { code = 2, stdout = "", stderr = "failed" }
    end)
    return {
      kill = function() end,
    }
  end

  local result = {}
  local exit_code
  search.find_async(dir, nil, {}, function(path)
    result[#result + 1] = path
  end, function(code)
    exit_code = code
  end)

  search._has_ripgrep = original_has_ripgrep
  vim.system = original_system
  vim.wait(1000, function()
    return exit_code ~= nil
  end)

  eq(result, { markdown })
  eq(exit_code, 0)
end

T["find_files_async yields before returning results"] = function()
  local dir = Obsidian.dir
  local a = tostring(dir / "a.md")
  local b = tostring(dir / "b.md")
  vim.fn.writefile({}, a)
  vim.fn.writefile({}, b)

  local result
  fs.find_files_async(dir, { batch_size = 1 }, function(paths)
    result = paths
  end)

  eq(result, nil)
  vim.wait(1000, function()
    return result ~= nil
  end)
  eq(result, { a, b })
end

return T
