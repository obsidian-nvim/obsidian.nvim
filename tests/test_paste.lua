local eq = MiniTest.expect.equality
local api = require "obsidian.api"
local attachment = require "obsidian.attachment"
local clipboard = require "obsidian.clipboard"
local html = require "obsidian.html"
local paste = require "obsidian.paste"
local webpage = require "obsidian.webpage"

local buf, original_buf, cleanups
local function defer(fn)
  table.insert(cleanups, 1, fn)
end

local function stub(mod, key, value)
  local original = mod[key]
  mod[key] = value
  defer(function()
    mod[key] = original
  end)
end

local function stub_text(text)
  stub(clipboard, "get_text", function()
    return text
  end)
end

local function lines()
  return vim.api.nvim_buf_get_lines(buf, 0, -1, false)
end

local function set_lines(replacement)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, replacement)
end

local T = MiniTest.new_set {
  hooks = {
    pre_case = function()
      original_buf = vim.api.nvim_get_current_buf()
      buf = vim.api.nvim_create_buf(false, true)
      vim.api.nvim_set_current_buf(buf)
      cleanups = {}
      stub(clipboard, "get_image_format", function() end)
      stub(clipboard, "get_html", function() end)
    end,
    post_case = function()
      for _, cleanup in ipairs(cleanups) do
        cleanup()
      end
      vim.api.nvim_set_current_buf(original_buf)
      vim.api.nvim_buf_delete(buf, { force = true })
    end,
  },
}

T["the paste command falls back to plain text without splitting UTF-8"] = function()
  stub_text "è"
  set_lines { "🐈x" }
  require("obsidian.commands").handle_command { fargs = { "paste" }, range = 0 }
  eq({ "🐈èx" }, lines())
  eq({ 1, #"🐈" }, vim.api.nvim_win_get_cursor(0))
end

T["forces a bare URL to raw text"] = function()
  stub_text "https://example.com/a\n"
  paste.paste { kind = "url", url_as = "raw" }
  eq({ "https://example.com/a" }, lines())
end

T["rejects non-URLs when the URL kind is forced"] = function()
  stub_text "not a URL"
  paste.paste { kind = "url" }
  eq({ "" }, lines())
end

T["inserts a fetched URL title at the tracked position after edits"] = function()
  stub_text "https://example.com/a"
  local finish
  stub(webpage, "title_from_url_async", function(target, _, callback)
    eq("https://example.com/a", target)
    finish = callback
  end)
  set_lines { "first", "second" }
  vim.api.nvim_win_set_cursor(0, { 1, 4 })
  paste.paste { url_as = "link" }

  vim.api.nvim_buf_set_lines(buf, 0, 0, false, { "new line" })
  vim.api.nvim_win_set_cursor(0, { 3, 3 })
  finish "Example"
  eq(
    true,
    vim.wait(1000, function()
      return lines()[2] == "first[Example](https://example.com/a)"
    end)
  )
  eq({ 3, 3 }, vim.api.nvim_win_get_cursor(0))
end

T["pastes a clipboard image with an explicit format and destination"] = function()
  local original_obsidian = Obsidian
  defer(function()
    Obsidian = original_obsidian
  end)
  Obsidian = {
    opts = {
      attachments = {
        confirm_img_paste = false,
        img_text_func = require("obsidian.builtin").img_text_func,
      },
      link = { style = "wiki" },
    },
  }
  stub(clipboard, "save_image", function(path, format)
    eq("diagram.png", path)
    eq("png", format)
    return true
  end)
  paste.paste { kind = "image", path = "diagram", image_format = "png" }
  eq({ "![[diagram.png]]" }, lines())
end

T["recognizes a file URI and formats the attachment for the source buffer"] = function()
  local path = vim.fn.tempname() .. " with spaces.pdf"
  vim.fn.writefile({ "test" }, path)
  defer(function()
    vim.fn.delete(path)
  end)
  local source = vim.uri_from_fname(path)
  stub_text(source)
  stub(api, "confirm", function()
    return "Attach"
  end)
  stub(attachment, "add", function(src, opts)
    eq(source, src)
    eq({ bufnr = buf, insert = false }, opts)
    return "/vault/assets/file.pdf"
  end)
  stub(attachment, "format_reference", function(dst, opts)
    eq("/vault/assets/file.pdf", dst)
    eq({ bufnr = buf, embed = false }, opts)
    return "[file](assets/file.pdf)"
  end)
  paste.paste()
  eq({ "[file](assets/file.pdf)" }, lines())
end

if vim.fn.executable "pandoc" == 1 then
  T["converts clipboard HTML with Pandoc"] = function()
    stub(clipboard, "get_html", function()
      return "<p>hello <strong>world</strong></p>"
    end)
    paste.paste { kind = "html", backend = "pandoc" }
    eq(
      true,
      vim.wait(10000, function()
        return lines()[1] == "hello **world**"
      end)
    )
  end
end

local function setup_paste_handler(previous)
  stub(vim, "paste", previous)
  stub(vim.g, "obsidian_auto_paste", nil)
  stub(package.loaded, "obsidian.paste", nil)
  vim.b.obsidian_buffer = true
  require("obsidian.paste").setup()
end

T["converts streamed HTML once the clipboard text matches"] = function()
  setup_paste_handler(function()
    error "Expected smart paste to consume the HTML"
  end)
  stub_text "hello\r\nworld\r\n"
  stub(clipboard, "get_html", function()
    return "<p>hello</p><p>world</p>"
  end)
  stub(html, "to_markdown_async", function(content, _, callback)
    eq("<p>hello</p><p>world</p>", content)
    callback "hello\nworld"
  end)
  set_lines { "anchor" }
  eq(true, vim.paste({ "hel" }, 1))
  eq(true, vim.paste({ "lo", "world" }, 3))
  eq(
    true,
    vim.wait(1000, function()
      return vim.deep_equal({ "anchor", "hello", "world" }, lines())
    end)
  )
end

T["delegates a different selection without probing clipboard image or HTML"] = function()
  local delegated
  setup_paste_handler(function(text, phase)
    delegated = { text, phase }
    return true
  end)
  stub_text "system clipboard"
  stub(clipboard, "get_image_format", function()
    error "Unexpected clipboard image probe"
  end)
  stub(clipboard, "get_html", function()
    error "Unexpected clipboard HTML read"
  end)
  eq(true, vim.paste({ "pri" }, 1))
  eq(true, vim.paste({ "mary", "selection" }, 3))
  eq({ { "primary", "selection" }, -1 }, delegated)
end

return T
