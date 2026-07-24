local commands = require "obsidian.lsp.commands"

---@class obsidian.lsp.CodeActionData
---@field title string|fun(note: obsidian.Note): string
---@field cond fun(note: obsidian.Note, params: lsp.CodeActionParams?): boolean
---@field arguments? fun(note: obsidian.Note, params: lsp.CodeActionParams?): any[]

---@class obsidian.lsp.CodeAction : lsp.CodeAction
---@field data obsidian.lsp.CodeActionData

local log = require "obsidian.log"

---@type table<string, obsidian.lsp.CodeAction>
local code_actions = {}
---@type table<string, fun()>
local unregister_commands = {}

local function unregister(name)
  local cleanup = unregister_commands[name]
  if cleanup then
    cleanup()
    unregister_commands[name] = nil
  end
end

---@class obsidian.lsp.CodeActionOpts
---@field name string unique name
---@field title string|fun(note: obsidian.Note): string text display in code action interface
---@field cond? fun(note: obsidian.Note, params: lsp.CodeActionParams?): boolean function used to determine whether code action is shown
---@field arguments? fun(note: obsidian.Note, params: lsp.CodeActionParams?): any[] command arguments, resolved at request time
---@field fn? function

---Register a new command.
---@param opts obsidian.lsp.CodeActionOpts
local add = function(opts)
  -- TODO: validate
  local title = type(opts.title) == "string" and opts.title or ""
  local action = {
    title = title,
    command = {
      title = title,
      command = "obsidian." .. opts.name,
      -- TODO: kind
    },
    data = {
      title = opts.title,
      cond = opts.cond or function()
        return true
      end,
      arguments = opts.arguments,
      -- TODO: preview?
    },
  }

  unregister(opts.name)
  if opts.fn then
    unregister_commands[opts.name] = commands.register(opts.name, opts.fn)
  end
  code_actions[opts.name] = action
end

---Resolve the buffer and LSP position a code action was requested for.
---@param params lsp.CodeActionParams|?
---@return integer|? bufnr
---@return lsp.Position|? position
local function resolve_position(params)
  if not params then
    return nil, nil
  end
  return vim.uri_to_bufnr(params.textDocument.uri), params.range.start
end

local function in_visual()
  return (vim.api.nvim_get_mode().mode:find "v") ~= nil
end

local function is_recording_audio()
  return require("obsidian.core-plugins.audio_recorder").is_recording()
end

local function cache_enabled()
  return require("obsidian.cache").is_enabled()
end

---@return string?
local function resolve_cursor_attachment()
  local _, _, _, ref = require("obsidian.api").cursor_link()
  if not ref then
    return nil
  end
  return require("obsidian.attachment")._resolve(ref.target, { bufnr = 0 })
end

local function has_extractable_attachment()
  local path = resolve_cursor_attachment()
  if not path then
    return false
  end
  return require("obsidian.extract").can_extract(path)
end

local function extract_attachment_text()
  local path = resolve_cursor_attachment()
  if not path then
    return log.warn "No attachment link found under cursor"
  end

  local extract = require "obsidian.extract"
  local ok, reason = extract.can_extract(path)
  if not ok then
    return log.warn("Cannot extract text from '%s': %s", path, reason)
  end

  log.info("Extracting text from '%s'", path)
  extract.extract(path, function(err, result)
    if err then
      return log.err("Failed to extract text from '%s': %s", path, err)
    end
    assert(result, "missing extraction result")
    vim.fn.setreg('"', result.text)
    log.info 'Extracted text saved to register "'
  end)
end

local default_actions = {
  add_property = {
    title = "Add file property",
  },

  merge_note = {
    title = "Merge current note into another note",
  },

  move_note = {
    title = "Move current note to another folder",
  },

  delete_note = {
    title = "Delete current note",
  },

  link = {
    title = "Link cursor text to an existing note",
    arguments = function(_, params)
      return { params.range, vim.uri_to_bufnr(params.textDocument.uri) }
    end,
  },

  link_new = {
    title = "Link cursor text to a new note",
    arguments = function(_, params)
      return { params.range, vim.uri_to_bufnr(params.textDocument.uri) }
    end,
  },

  extract_note = {
    title = "Extract selected text to a new note",
    cond = in_visual,
  },

  insert_template = {
    title = "Insert template at cursor",
    cond = function()
      return Obsidian.opts.templates.enabled == true
    end,
  },

  start_presentation = {
    title = "Start presentation",
    cond = function()
      return Obsidian.opts.slides.enabled == true
    end,
  },

  add_attachment = {
    title = "Add attachment from folder, filepath or url",
  },

  link_suggestions = {
    title = "List unlinked outgoing mentions",
    cond = cache_enabled,
  },

  backlink_suggestions = {
    title = "List unlinked incoming mentions",
    cond = cache_enabled,
  },

  extract_attachment_text = {
    title = "Extract attachment text under cursor",
    cond = has_extractable_attachment,
    fn = extract_attachment_text,
  },

  insert_link = {
    title = "Insert internal link at cursor",
  },

  unlink = {
    title = "Remove link under cursor",
    cond = function(_, params)
      local bufnr, position = resolve_position(params)
      local link_type = select(2, require("obsidian.api").cursor_link(bufnr, position))
      -- TODO: trigger for footnote refs, and prompt to delete footnote entry
      return link_type == "wiki" or link_type == "markdown" or link_type == "autolink"
    end,
    arguments = function(_, params)
      local bufnr, position = resolve_position(params)
      return { bufnr, position }
    end,
  },

  insert_tag = {
    title = "Insert tag at cursor",
  },

  --- TODO: add_alias
  add_tag = {
    title = "Add tag to frontmatter",
  },

  toggle_recording = {
    title = function()
      return is_recording_audio() and "Stop recording audio" or "Start recording audio as attachment"
    end,
  },

  add_bookmark = {
    title = function()
      local actions = require "obsidian.actions"
      local ctx = actions._bookmark_context()
      if not ctx then
        return "Bookmark current location"
      end
      return "Bookmark " .. ctx.label
    end,
  },
}

---@param name string
local del = function(name)
  code_actions[name] = nil
  unregister(name)
end

for name, opts in pairs(default_actions) do
  ---@type obsidian.lsp.CodeActionOpts
  local action_opts = vim.tbl_extend("force", opts, { name = name })
  add(action_opts)
end

return {
  actions = code_actions,
  add = add,
  del = del,
}
