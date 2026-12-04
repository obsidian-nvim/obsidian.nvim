local grammar = require "obsidian.lib.moment.grammar"

----------------------------------------------------
-- Token handlers
----------------------------------------------------

local handlers = {}

local function ordinal_suffix(n)
  local mod100 = n % 100
  if mod100 >= 11 and mod100 <= 13 then
    return "th"
  end
  local mod10 = n % 10
  if mod10 == 1 then
    return "st"
  elseif mod10 == 2 then
    return "nd"
  elseif mod10 == 3 then
    return "rd"
  end
  return "th"
end

local function iso_weekday(wday)
  return ((wday + 5) % 7) + 1
end

local function week_of_year(date)
  local jan1 = os.date("*t", os.time { year = date.year, month = 1, day = 1 })
  return math.floor((date.yday + (jan1.wday - 1) - 1) / 7) + 1
end

local function shift_week(date, time, start_of_week)
  local day_offset = (1 - (start_of_week or 1)) % 7
  if day_offset == 0 then
    return date, time
  end

  local shifted_time = time + (day_offset * 86400)
  return os.date("*t", shifted_time), shifted_time
end

local function iso_week(date, time, start_of_week)
  date, time = shift_week(date, time, start_of_week)
  local wday = iso_weekday(date.wday)
  local thursday = time + (4 - wday) * 86400
  local thursday_date = os.date("*t", thursday)
  return math.floor((thursday_date.yday - 1) / 7) + 1
end

local function iso_week_year(date, time, start_of_week)
  date, time = shift_week(date, time, start_of_week)
  local wday = iso_weekday(date.wday)
  local thursday = time + (4 - wday) * 86400
  return os.date("*t", thursday).year
end

handlers["YYYY"] = function(d)
  return string.format("%04d", d.year)
end
handlers["YY"] = function(d)
  return string.format("%02d", d.year % 100)
end

handlers["MMMM"] = function(d)
  return grammar.months[d.month]
end
handlers["MMM"] = function(d)
  return grammar.months[d.month]:sub(1, 3)
end
handlers["MM"] = function(d)
  return string.format("%02d", d.month)
end
handlers["M"] = function(d)
  return d.month
end

handlers["DD"] = function(d)
  return string.format("%02d", d.day)
end
handlers["D"] = function(d)
  return d.day
end
handlers["Do"] = function(d)
  return tostring(d.day) .. ordinal_suffix(d.day)
end
handlers["DDD"] = function(d)
  return d.yday
end
handlers["DDDD"] = function(d)
  return string.format("%03d", d.yday)
end

handlers["HH"] = function(d)
  return string.format("%02d", d.hour)
end
handlers["H"] = function(d)
  return d.hour
end

handlers["hh"] = function(d)
  local h = d.hour % 12
  if h == 0 then
    h = 12
  end
  return string.format("%02d", h)
end

handlers["h"] = function(d)
  local h = d.hour % 12
  if h == 0 then
    h = 12
  end
  return h
end

handlers["mm"] = function(d)
  return string.format("%02d", d.min)
end
handlers["m"] = function(d)
  return d.min
end

handlers["ss"] = function(d)
  return string.format("%02d", d.sec)
end
handlers["s"] = function(d)
  return d.sec
end

handlers["A"] = function(d)
  return d.hour < 12 and "AM" or "PM"
end
handlers["a"] = function(d)
  return d.hour < 12 and "am" or "pm"
end

handlers["dddd"] = function(d)
  return grammar.weekdays[d.wday]
end
handlers["ddd"] = function(d)
  return grammar.weekdays[d.wday]:sub(1, 3)
end
handlers["dd"] = function(d)
  return grammar.weekdays[d.wday]:sub(1, 2)
end
handlers["d"] = function(d)
  return d.wday - 1
end
handlers["E"] = function(d)
  return iso_weekday(d.wday)
end
handlers["w"] = function(d)
  return week_of_year(d)
end
handlers["ww"] = function(d)
  return string.format("%02d", week_of_year(d))
end
handlers["W"] = function(d, time, start_of_week)
  return iso_week(d, time, start_of_week)
end
handlers["WW"] = function(d, time, start_of_week)
  return string.format("%02d", iso_week(d, time, start_of_week))
end
handlers["Q"] = function(d)
  return math.floor((d.month - 1) / 3) + 1
end
handlers["Qo"] = function(d)
  local q = math.floor((d.month - 1) / 3) + 1
  return tostring(q) .. ordinal_suffix(q)
end
handlers["Wo"] = function(d, time, start_of_week)
  local w = iso_week(d, time, start_of_week)
  return tostring(w) .. ordinal_suffix(w)
end
handlers["GGGG"] = function(d, time, start_of_week)
  return string.format("%04d", iso_week_year(d, time, start_of_week))
end
handlers["GG"] = function(d, time, start_of_week)
  return string.format("%02d", iso_week_year(d, time, start_of_week) % 100)
end
handlers["Z"] = function(_, time)
  local offset = os.date("%z", time)
  return string.sub(offset, 1, 3) .. ":" .. string.sub(offset, 4, 5)
end
handlers["ZZ"] = function(_, time)
  return os.date("%z", time)
end
handlers["X"] = function(_, time)
  return math.floor(time)
end
handlers["x"] = function(_, time)
  return math.floor(time * 1000)
end

---@param time number
---@param fmt string
---@param start_of_week? integer 0 is Sunday, 1 is Monday, ..., 6 is Saturday.
---@return string
return function(time, fmt, start_of_week)
  local date = os.date("*t", time)
  local ast = grammar.parse_format(fmt)
  local out = {}

  for _, node in ipairs(ast) do
    if node.type == "token" then
      local handler = assert(handlers[node.value], "Missing Moment format handler")
      out[#out + 1] = tostring(handler(date, time, start_of_week))
    else
      out[#out + 1] = node.value
    end
  end

  return table.concat(out)
end
