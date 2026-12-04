local P, C, Ct = vim.lpeg.P, vim.lpeg.C, vim.lpeg.Ct

local M = {
  months = {
    "January",
    "February",
    "March",
    "April",
    "May",
    "June",
    "July",
    "August",
    "September",
    "October",
    "November",
    "December",
  },
  weekdays = { "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday" },
}

local long_formats = {
  L = "MM/DD/YYYY",
  LL = "MMMM D, YYYY",
  LLL = "MMMM D, YYYY h:mm A",
  LLLL = "dddd, MMMM D, YYYY h:mm A",
  LT = "h:mm A",
  LTS = "h:mm:ss A",
}

-- Match longer tokens before their prefixes.
local tokens = [[
YYYY GGGG MMMM dddd DDDD LLLL
MMM ddd DDD LTS LLL
GG YY MM DD Do HH hh ZZ Qo Wo WW ww mm ss dd LL LT
M D H h m s Z W w A a d E Q X x L
]]
local token_pattern = P(false)
for name in tokens:gmatch "%S+" do
  token_pattern = token_pattern + P(name) / function()
    return { type = "token", value = name }
  end
end

local literal = P "[" * C((P(1) - P "]") ^ 0) * P "]" / function(value)
  return { type = "literal", value = value }
end
local text = C(P(1)) / function(value)
  return { type = "text", value = value }
end
local grammar = Ct((literal + token_pattern + text) ^ 0)

---@class obsidian.moment.FormatNode
---@field type "token"|"literal"|"text"
---@field value string

---@param fmt string
---@return obsidian.moment.FormatNode[]
function M.parse_format(fmt)
  local out = {}
  for _, node in ipairs(grammar:match(fmt)) do
    local expanded = node.type == "token" and long_formats[node.value]
    if expanded then
      vim.list_extend(out, grammar:match(expanded))
    else
      out[#out + 1] = node
    end
  end
  return out
end

return M
