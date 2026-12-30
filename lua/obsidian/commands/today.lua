local log = require "obsidian.log"
local date_util = require "obsidian.date"

---@param data obsidian.commands.Args
return function(data)
  local arg = string.gsub(data.args, " ", "")
  local daily = require "obsidian.daily"
  local note

  if string.len(arg) > 0 then
    local offset = tonumber(arg)
    if offset ~= nil then -- It's a numeric offset
      ---@diagnostic disable-next-line: param-type-mismatch
      note = daily.daily { offset = offset }
    else -- Try parsing as a formatted date
      local date, err = date_util.parse(arg)
      if date then
        ---@diagnostic disable-next-line: param-type-mismatch
        note = daily.daily { date = os.time(date) }
      else
        log.err(
          string.format(
            "Invalid argument: %s (expected integer offset or date in format like YYYY-MM-DD)\nErr: %s",
            arg,
            err
          )
        )
        return
      end
    end
  else
    note = daily.today()
  end
  daily.open(note)
end
