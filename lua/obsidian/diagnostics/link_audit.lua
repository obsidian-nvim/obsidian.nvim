--- On-demand, cross-file checks. Never run a vault search from a document pull.
local M = {}
local active = {}

---@param win integer
function M.run(win)
  local buf = vim.api.nvim_win_get_buf(win)
  if not vim.b[buf].obsidian_buffer then
    return require("obsidian.log").warn "Open a vault note to check its outgoing links."
  end
  local source = vim.api.nvim_buf_get_name(buf)
  local api = require "obsidian.api"
  local ws = api.find_workspace(source)
  if not ws or ws ~= Obsidian.workspace then
    return
  end
  local tick = vim.api.nvim_buf_get_changedtick(buf)
  local groups, order, items = {}, {}, {}
  local document = require("obsidian.document").get(buf)
  require("obsidian.diagnostics.references").each_ref(document, function(ref)
    local target = vim.uri_decode(ref.target)
    if
      ref.kind == "footnote"
      or target == ""
      or ref.anchor == ""
      or ref.block == ""
      or target:match "^%^%^"
      or require("obsidian.uri").is_uri(target)
    then
      return
    end
    if not groups[target] then
      groups[target] = {}
      order[#order + 1] = target
    end
    table.insert(groups[target], ref)
  end)

  local token = {}
  active[win] = token
  local function current()
    if active[win] ~= token then
      return false
    end
    if
      not vim.api.nvim_win_is_valid(win)
      or vim.api.nvim_win_get_buf(win) ~= buf
      or Obsidian.workspace ~= ws
      or vim.api.nvim_buf_get_changedtick(buf) ~= tick
      or vim.api.nvim_buf_get_name(buf) ~= source
    then
      active[win] = nil
      return false
    end
    return true
  end
  local function finding(ref, message)
    table.insert(items, {
      bufnr = buf,
      lnum = ref.range.start_row + 1,
      col = ref.range.start_col + 1,
      end_col = ref.range.end_col,
      type = "W",
      text = message,
    })
  end
  local function ambiguous(ref, paths)
    local choices = {}
    for _, path in ipairs(paths) do
      choices[#choices + 1] = vim.fs.relpath(tostring(ws.root), path) or path
    end
    table.sort(choices)
    finding(ref, ("Ambiguous link. Qualify the target path, e.g. '%s' or '%s'."):format(choices[1], choices[2]))
  end
  local function missing(ref)
    if ref.embed then
      finding(ref, ("No target found for embed '%s'. Check its name and folder."):format(ref.target))
    end -- A normal link to a future note is not a problem.
  end

  -- One asynchronous resolver at a time; repeated references share a lookup.
  local i = 0
  local function step()
    if not current() then
      return
    end
    i = i + 1
    local target = order[i]
    if not target then
      active[win] = nil
      table.sort(items, function(a, b)
        return a.lnum < b.lnum or a.lnum == b.lnum and a.col < b.col
      end)
      vim.fn.setloclist(win, {}, " ", { title = "Obsidian: outgoing link audit", items = items })
      if #items == 0 then
        require("obsidian.log").info "No outgoing link problems found."
      elseif vim.api.nvim_get_current_win() == win then
        vim.cmd.lopen()
      end
      return
    end
    local group = groups[target]
    if require("obsidian.attachment").is_attachment_path(target) then
      require("obsidian.attachment")._resolve_async(
        group[1].target,
        { filename = source },
        function(path, _, candidates)
          if current() then
            for _, ref in ipairs(group) do
              if candidates and #candidates > 1 then
                ambiguous(ref, candidates)
              elseif not path then
                missing(ref)
              end
            end
            step()
          end
        end
      )
    else
      local anchors, blocks = false, false
      for _, ref in ipairs(group) do
        anchors, blocks = anchors or ref.anchor ~= nil, blocks or ref.block ~= nil
      end
      require("obsidian.search").resolve_note_async(target, function(notes)
        if not current() then
          return
        end
        for _, ref in ipairs(group) do
          local paths = {}
          for _, note in ipairs(notes) do
            if
              (not ref.anchor or note:resolve_anchor_link(vim.uri_decode(ref.anchor)))
              and (not ref.block or note:resolve_block(vim.uri_decode(ref.block)))
            then
              paths[#paths + 1] = tostring(note.path)
            end
          end
          if #paths > 1 then
            ambiguous(ref, paths)
          elseif #notes == 0 then
            missing(ref)
          elseif #paths == 0 then
            finding(
              ref,
              ("Target '%s' exists but the referenced heading or block was not found. Update the fragment."):format(
                target
              )
            )
          end
        end
        step()
      end, {
        dir = ws.root,
        buf_dir = vim.fs.dirname(source),
        notes = {
          collect_anchor_links = anchors,
          collect_blocks = blocks,
          max_lines = (anchors or blocks) and 2147483647 or nil,
        },
      })
    end
  end
  step()
end

return M
