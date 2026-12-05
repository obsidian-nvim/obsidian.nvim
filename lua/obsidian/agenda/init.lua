local dates = require "obsidian.agenda.dates"
local views = require "obsidian.agenda.views"
local resolvers = require "obsidian.resolvers"
local log = require "obsidian.log"

local M = {}
local request_id = 0
local markers = { scheduled = "S", due = "D", overdue = "!", undated = "?", date = "-" }

---@param view obsidian.agenda.View
local function open_quickfix(view)
  local entries = {}
  for _, section in ipairs(view.sections) do
    for _, occ in ipairs(section.items) do
      local item = occ.item
      local priority = item.priority and string.format("[#%s] ", item.priority) or ""
      entries[#entries + 1] = {
        filename = item.path,
        lnum = item.lnum or 1,
        col = item.col or 1,
        text = string.format("[%s] %s %s%s", section.title, markers[occ.kind], priority, item.title),
        user_data = { obsidian_agenda_item = item, obsidian_agenda_occurrence = occ },
      }
    end
  end
  vim.fn.setqflist({}, " ", { title = view.title, items = entries })
  vim.cmd "copen"
end

---@param name string|nil
---@return boolean
local function valid_view(name)
  return name == "day" or name == "week" or name == "month" or name == "year" or name == "todo" or name == nil
end

---@param opts? obsidian.agenda.OpenOpts
M.open = function(opts)
  opts = opts or {}
  local view = opts.view or Obsidian.opts.agenda.default_view or "week"
  if not valid_view(view) then
    log.err("Unknown agenda view: " .. tostring(view))
    return
  end
  local date = opts.date or os.time()
  request_id = request_id + 1
  local id = request_id
  resolvers.resolve(
    "agenda",
    { view = view, date = date },
    vim.schedule_wrap(function(items, err)
      if items and not err and id == request_id then
        open_quickfix(views.build(view, items, date))
      end
    end)
  )
end

---@param args string[]
---@return obsidian.agenda.ViewName?, integer?
M.parse_args = function(args)
  ---@type string|nil
  local view_name = args[1]
  local date_arg = args[2]

  if view_name and not valid_view(view_name) then
    date_arg = view_name
    view_name = nil
  end

  local date
  if date_arg then
    date = dates.parse(date_arg)
    if not date then
      error("Invalid agenda date: " .. tostring(date_arg))
    end
  end

  ---@cast view_name obsidian.agenda.ViewName|nil
  return view_name, date
end

return M
