--- Smart paste from the system clipboard or a Neovim paste event.
local api = require "obsidian.api"
local attachment = require "obsidian.attachment"
local clipboard = require "obsidian.clipboard"
local log = require "obsidian.log"
local Path = require "obsidian.path"
local url = require "obsidian.url"

local M = {}

---@alias obsidian.paste.Kind "auto"|"html"|"url"|"image"

---@alias obsidian.paste.ImageFormat "avif"|"bmp"|"gif"|"jpeg"|"jxl"|"png"|"webp"

---@class obsidian.paste.Opts
---@field kind? obsidian.paste.Kind Defaults to auto: image, URL, local file, HTML, then plain text.
---@field backend? obsidian.html.Backend Override the configured HTML conversion backend.
---@field url_as? "link"|"raw" How to paste a URL. Prompts by default.
---@field path? string|obsidian.Path Exact destination for a clipboard image.
---@field name? string Image name resolved relative to the configured attachment folder.
---@field image_format? obsidian.paste.ImageFormat Override clipboard image format detection.

local ns = vim.api.nvim_create_namespace "obsidian.paste"

---@class obsidian.paste.Location
---@field bufnr integer
---@field win integer
---@field mark integer
---@field cursor [integer, integer]

---@return obsidian.paste.Location
local function record_location()
  local bufnr, win, row, col = unpack(api.get_active_window_cursor_location())
  local line = vim.api.nvim_get_current_line()
  -- Insert after the cursor character, like `p`, without splitting UTF-8.
  local insert_col = col < #line and col + 1 + vim.str_utf_end(line, col + 1) or #line
  local mark = vim.api.nvim_buf_set_extmark(bufnr, ns, row - 1, insert_col, {})
  return { bufnr = bufnr, win = win, mark = mark, cursor = { row, col } }
end

---@param loc obsidian.paste.Location
local function discard_location(loc)
  if vim.api.nvim_buf_is_valid(loc.bufnr) then
    vim.api.nvim_buf_del_extmark(loc.bufnr, ns, loc.mark)
  end
end

---@param text string
---@param loc obsidian.paste.Location
local function insert(text, loc)
  if not vim.api.nvim_buf_is_loaded(loc.bufnr) then
    discard_location(loc)
    return
  end

  local row, col = unpack(vim.api.nvim_buf_get_extmark_by_id(loc.bufnr, ns, loc.mark, {}))
  discard_location(loc)
  if not row or not col then
    return
  end

  local lines = vim.split(text, "\n", { plain = true })
  local ok, end_row, end_col
  if #lines == 1 then
    ok = pcall(vim.api.nvim_buf_set_text, loc.bufnr, row, col, row, col, lines)
    end_row, end_col = row + 1, col + #text
  else
    ok = pcall(vim.api.nvim_buf_set_lines, loc.bufnr, row + 1, row + 1, false, lines)
    end_row, end_col = row + 1 + #lines, #lines[#lines]
  end
  if not ok then
    return log.warn "Paste target changed before the content was ready"
  end

  -- Don't move a cursor that has left the original paste location.
  if
    vim.api.nvim_get_current_win() == loc.win
    and vim.api.nvim_get_current_buf() == loc.bufnr
    and vim.deep_equal(vim.api.nvim_win_get_cursor(loc.win), loc.cursor)
  then
    local last = lines[#lines]
    local offset = last ~= "" and vim.str_utf_start(last, #last) or 0
    pcall(vim.api.nvim_win_set_cursor, loc.win, { end_row, math.max(end_col - 1 + offset, 0) })
  end
end

---@param loc obsidian.paste.Location
local function abort(loc)
  discard_location(loc)
  log.warn "Paste aborted"
end

---@param text string
---@return string?
local function resolve_path(text)
  local path = vim.trim(text):gsub('^"(.*)"$', "%1"):gsub("^'(.*)'$", "%1")
  if vim.startswith(path, "file://") then
    local ok, filename = pcall(vim.uri_to_fname, path)
    if not ok then
      return nil
    end
    path = filename
  elseif not (path:match "^/" or path:match "^~/" or path:match "^%a:[/\\]") then
    return nil
  end

  path = vim.fs.normalize(path, { expand_env = false })
  local stat = vim.uv.fs_stat(path)
  if not stat and path:sub(1, 1) == "/" then
    -- Terminals may shell-escape drag-and-drop paths. Prefer the literal path.
    path = path:gsub("\\(.)", "%1")
    stat = vim.uv.fs_stat(path)
  end
  return stat and stat.type == "file" and path or nil
end

---@param path string
---@param loc obsidian.paste.Location
local function paste_file(path, loc)
  local name, source = vim.fs.basename(path), vim.uri_from_fname(path)
  local choice = api.confirm(("How to handle '%s'?"):format(name), "&Attach\n&Embed\n&Link")
  if choice == "Link" then
    insert(url.format_markdown_link(source, name), loc)
  elseif choice == "Attach" or choice == "Embed" then
    local dst = attachment.add(source, { insert = false, bufnr = loc.bufnr })
    if dst then
      insert(attachment.format_reference(dst, { bufnr = loc.bufnr, embed = choice == "Embed" }), loc)
    else
      discard_location(loc)
    end
  else
    abort(loc)
  end
end

---@param target string
---@param loc obsidian.paste.Location
---@param url_as? "link"|"raw"
---@return vim.SystemObj?
local function paste_url(target, loc, url_as)
  if not url_as then
    local choice = api.confirm "Fetch link title?"
    if choice == "Yes" then
      url_as = "link"
    elseif choice == "No" then
      url_as = "raw"
    else
      abort(loc)
      return
    end
  end
  if url_as == "raw" then
    insert(target, loc)
  else
    return require("obsidian.webpage").title_from_url_async(
      target,
      nil,
      vim.schedule_wrap(function(title)
        insert(url.format_markdown_link(target, title), loc)
      end)
    )
  end
end

---@param content string
---@param loc obsidian.paste.Location
---@param backend? obsidian.html.Backend
---@return vim.SystemObj?
local function paste_html(content, loc, backend)
  return require("obsidian.html").to_markdown_async(
    content,
    { backend = backend },
    vim.schedule_wrap(function(markdown, err)
      if markdown then
        insert(markdown, loc)
      else
        discard_location(loc)
        log.err("Failed to convert clipboard HTML to markdown: %s", err)
      end
    end)
  )
end

---@param format obsidian.paste.ImageFormat
---@param loc obsidian.paste.Location
---@param opts obsidian.paste.Opts
local function paste_image(format, loc, opts)
  local config = Obsidian.opts.attachments
  local destination = opts.path
  if not destination then
    local name = opts.name and vim.trim(opts.name)
    if not name or name == "" then
      --- TODO: a more general attachment.name_func to handle new image attachment, file attachment, url converted to attachment naming
      local default_name = assert(config.img_name_func, "attachments.img_name_func is not configured")()
      name = default_name
      if not name or config.confirm_img_paste then
        name = api.input("Enter file name: ", { default = default_name, completion = "file" })
      end
      if not name or vim.trim(name) == "" then
        return abort(loc)
      end
    end
    destination = attachment.destination_path(vim.trim(name), loc.bufnr)
  end

  local path = Path.new(destination)
  if require("obsidian.util").contains_invalid_characters(tostring(path)) then
    log.warn "Links will not work with file names containing any of these characters in Obsidian: # ^ [ ] |"
  end
  local expected_suffix = "." .. format
  if not path.suffix then
    path = path:with_suffix(expected_suffix)
  elseif path.suffix ~= expected_suffix and not (format == "jpeg" and path.suffix == ".jpg") then
    discard_location(loc)
    return log.err(
      "invalid suffix for image name '%s', must be '%s'",
      path.suffix,
      format == "jpeg" and ".jpeg' or '.jpg" or expected_suffix
    )
  end

  if
    config.confirm_img_paste and api.confirm(("Saving image to '%s'. Do you want to continue?"):format(path)) ~= "Yes"
  then
    return abort(loc)
  end

  assert(path:parent()):mkdir { exist_ok = true, parents = true }
  local ok, err = clipboard.save_image(tostring(path), format)
  if not ok then
    discard_location(loc)
    return log.err("Failed to save image%s", err and err ~= "" and (": " .. err) or "")
  end
  local format_link = assert(config.img_text_func, "attachments.img_text_func is not configured")
  insert(format_link(path), loc)
end

---@param text string?
---@param opts obsidian.paste.Opts
---@param loc obsidian.paste.Location
---@param trust_clipboard boolean Whether the paste event came from the system clipboard.
---@return boolean handled
---@return vim.SystemObj? job
local function smart_paste(text, opts, loc, trust_clipboard)
  local kind = opts.kind or "auto"
  if (kind == "auto" and trust_clipboard) or kind == "image" then
    local format, err = opts.image_format, nil
    if not format then
      format, err = clipboard.get_image_format()
    end
    if format then
      paste_image(format, loc, opts)
      return true
    elseif kind == "image" then
      discard_location(loc)
      log.err(err or "There is no image data in the clipboard")
      return true
    end
  end

  if kind == "auto" or kind == "url" then
    local target = url.bare(text)
    if target then
      return true, paste_url(target, loc, opts.url_as)
    elseif kind == "url" then
      discard_location(loc)
      log.warn "Clipboard text is not a single HTTP(S) URL"
      return true
    end
  end

  if kind == "auto" and text then
    local path = resolve_path(text)
    if path then
      paste_file(path, loc)
      return true
    end
  end

  if (kind == "auto" and trust_clipboard) or kind == "html" then
    local content = clipboard.get_html()
    if content then
      return true, paste_html(content, loc, opts.backend)
    elseif kind == "html" then
      discard_location(loc)
      log.warn "No HTML content in clipboard"
      return true
    end
  end
  return false
end

--- Paste clipboard content at the cursor. Async results follow the original insertion point.
---@param opts? obsidian.paste.Opts
---@return vim.SystemObj? job
M.paste = function(opts)
  opts = opts or {}
  local loc = record_location()
  local text
  if opts.kind ~= "image" and opts.kind ~= "html" then
    text = clipboard.get_text()
  end
  local handled, job = smart_paste(text, opts, loc, true)
  if not handled then
    if text then
      insert(text, loc)
    else
      discard_location(loc)
      log.warn "Clipboard is empty"
    end
  end
  return job
end

---@param text string
---@return string
local function normalize_clipboard_text(text)
  return (text:gsub("\r\n", "\n"):gsub("\r", "\n"):gsub("\n$", ""))
end

local function should_intercept()
  return vim.g.obsidian_auto_paste ~= false and vim.b.obsidian_buffer == true and vim.fn.mode():sub(1, 1) ~= "c"
end

---@param lines string[]
---@return boolean
local function paste_event(lines)
  local text = table.concat(lines, "\n")
  -- On X11 a middle-click paste may come from PRIMARY rather than CLIPBOARD.
  local trust = normalize_clipboard_text(text) == normalize_clipboard_text(clipboard.get_text() or "")
  local loc = record_location()
  local handled = smart_paste(text, {}, loc, trust)
  if not handled then
    discard_location(loc)
  end
  return handled
end

local installed = false

--- Wrap vim.paste once, handling rich content in Obsidian buffers only.
M.setup = function()
  if installed or vim.g.obsidian_auto_paste == false then
    return
  end
  installed = true

  local previous = vim.paste
  ---@type string[]?
  local pending
  vim.paste = function(lines, phase)
    if pending then
      pending[#pending] = pending[#pending] .. (lines[1] or "")
      vim.list_extend(pending, lines, 2)
      if phase ~= 3 then
        return true
      end
      lines, phase, pending = pending, -1, nil
    end

    if should_intercept() then
      if phase == 1 then
        pending = vim.list_slice(lines)
        return true
      elseif phase == -1 and paste_event(lines) then
        return true
      end
    end
    return previous(lines, phase)
  end
end

return M
