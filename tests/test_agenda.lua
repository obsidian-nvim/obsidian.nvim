local h = dofile "tests/helpers.lua"
local new_set, eq = MiniTest.new_set, MiniTest.expect.equality

local agenda = require "obsidian.agenda"
local parser = require "obsidian.agenda.parser"
local dates = require "obsidian.agenda.dates"

local T = new_set()

T["parser"] = new_set()

T["parser"]["parses checkbox task metadata"] = function()
  local item = parser.parse_line("- [ ] Pay rent @due(2026-06-01) #home [#A]", { path = "daily.md", lnum = 3 })
  eq("todo", item.status)
  eq("Pay rent #home", item.title)
  eq("A", item.priority)
  eq({ "home" }, item.tags)
  eq("2026-06-01", dates.format(item.due))
  eq("daily.md", item.path)
  eq(3, item.lnum)
end

T["parser"]["parses scheduled date and done status"] = function()
  local item = parser.parse_line "- [x] Ship it @scheduled(2026-05-29) @done(2026-05-30)"
  eq("done", item.status)
  eq("Ship it", item.title)
  eq("2026-05-29", dates.format(item.scheduled))
  eq("2026-05-30", dates.format(item.done))
end

T["integration"] = h.temp_vault

T["integration"]["week respects start_of_week and includes undated"] = function()
  local views = require "obsidian.agenda.views"
  Obsidian.opts.date.start_of_week = 0
  local items = parser.parse_lines {
    "- [ ] Monday task @2026-06-01",
    "- [ ] No date",
  }
  local view = views.week(items, dates.parse "2026-06-03")
  eq("Obsidian Agenda: Week of 2026-05-31", view.title)
  eq("Undated", view.sections[#view.sections].title)
  eq("No date", view.sections[#view.sections].items[1].item.title)
end

local function quickfix(opts)
  local id = vim.fn.getqflist({ id = 0 }).id
  agenda.open(opts)
  eq(
    true,
    vim.wait(1000, function()
      return vim.fn.getqflist({ id = 0 }).id ~= id
    end)
  )
  return vim.fn.getqflist()
end

T["integration"]["custom agenda resolver can finish asynchronously"] = function()
  local date = dates.parse "2026-06-01"
  local context
  Obsidian.opts.resolvers.agenda = function(ctx, done)
    context = ctx
    vim.schedule(function()
      done { { title = "Async task", path = tostring(Obsidian.dir / "custom.md"), lnum = 3 } }
    end)
  end
  local entries = quickfix { view = "todo", date = date }
  eq({ view = "todo", date = date }, context)
  eq(1, #entries)
  eq("Async task", entries[1].user_data.obsidian_agenda_item.title)
  eq(3, entries[1].lnum)
end

T["integration"]["collects checkboxes only from matching daily notes"] = function()
  Obsidian.opts.daily_notes.folder = "journal"
  Obsidian.opts.daily_notes.date_format = "YYYY/MM/DD"
  local paths = h.mock_vault_contents(Obsidian.dir, {
    ["journal/2026/06/01.md"] = "# Monday\n1. [ ] First\n- [x] Done\n```md\n- [ ] Example\n```",
    ["journal/2026/06/02.md"] = "- [ ] Second @scheduled(2026-06-03)",
    ["journal/2026/06/31.md"] = "- [ ] Invalid date",
    ["journal/other.md"] = "- [ ] Not daily",
    ["2026/06/03.md"] = "- [ ] Wrong folder",
  })
  local entries = quickfix { view = "todo" }
  eq(2, #entries)
  eq(paths["journal/2026/06/01.md"], vim.api.nvim_buf_get_name(entries[1].bufnr))
  eq(2, entries[1].lnum)
  eq(4, entries[1].col)
  eq("2026-06-01", dates.format(entries[1].user_data.obsidian_agenda_item.date))
  local second = entries[2].user_data.obsidian_agenda_item
  eq("Second", second.title)
  eq(nil, second.date)
  eq("2026-06-03", dates.format(second.scheduled))
  Obsidian.opts.agenda.views.todo.show_done = true
  eq(3, #quickfix { view = "todo" })
end

T["integration"]["uses notes_subdir and strftime when configured"] = function()
  Obsidian.opts.notes_subdir = "notes"
  Obsidian.opts.daily_notes.date_format = "%Y-%m-%d"
  h.mock_vault_contents(Obsidian.dir, {
    ["notes/2026-06-01.md"] = "- [ ] In notes",
    ["2026-06-01.md"] = "- [ ] Outside notes",
  })
  local entries = quickfix { view = "day", date = dates.parse "2026-06-01" }
  eq(1, #entries)
  eq("In notes", entries[1].user_data.obsidian_agenda_item.title)
end

return T
