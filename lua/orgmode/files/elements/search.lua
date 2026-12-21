local Date = require('orgmode.objects.date')

---@class OrgSearch
---@field term string
---@field expressions table
---@field or_items OrgOrItem[]
---@field todo_search? OrgTodoMatch
local Search = {}
Search.__index = Search

---@class OrgSearchable
---@field props table<string, string>
---@field tags string|string[]
---@field category? string Agenda category to also match against bare names
---@field todo string

---@class OrgOrItem
---@field and_items OrgAndItem[]
local OrItem = {}
OrItem.__index = OrItem

---@class OrgAndItem
---@field contains OrgMatchable[]
---@field excludes OrgMatchable[]
local AndItem = {}
AndItem.__index = AndItem

---@alias OrgMatchable OrgTagMatch|OrgPropertyMatch

---@class OrgTagMatch
---@field value? string
---@field folded_value? string
---@field regex? vim.regex
---@field scope? 'tag'|'category'
local TagMatch = {}
TagMatch.__index = TagMatch

---@alias OrgPropertyMatch OrgPropertyDateMatch|OrgPropertyStringMatch|OrgPropertyNumberMatch|OrgPropertyRegexMatch
local PropertyMatch = {}
PropertyMatch.__index = PropertyMatch

---@alias OrgPropertyMatchOperator '='|'<>'|'<'|'<='|'>'|'>='

---@class OrgPropertyDateMatch
---@field name string
---@field operator OrgPropertyMatchOperator
---@field value OrgDate
local PropertyDateMatch = {}
PropertyDateMatch.__index = PropertyDateMatch

---@class OrgPropertyStringMatch
---@field name string
---@field operator OrgPropertyMatchOperator
---@field value string
---@field folded_value? string
local PropertyStringMatch = {}
PropertyStringMatch.__index = PropertyStringMatch

---@class OrgPropertyRegexMatch
---@field name string
---@field regex vim.regex
local PropertyRegexMatch = {}
PropertyRegexMatch.__index = PropertyRegexMatch

---@class OrgPropertyNumberMatch
---@field name string
---@field operator OrgPropertyMatchOperator
---@field value number
local PropertyNumberMatch = {}
PropertyNumberMatch.__index = PropertyNumberMatch

---@class OrgTodoMatchAndItem
---@field operator string
---@field value string

---@class OrgTodoMatch
---@field orItems OrgTodoMatchAndItem[][]
local TodoMatch = {}
TodoMatch.__index = TodoMatch

---@type table<OrgPropertyMatchOperator, fun(a: string|number|OrgDate, b: string|number|OrgDate): boolean>
local OPERATORS = {
  ['='] = function(a, b)
    local result = a == b
    return result
  end,
  ['<='] = function(a, b)
    return a <= b
  end,
  ['<'] = function(a, b)
    return a < b
  end,
  ['>='] = function(a, b)
    return a >= b
  end,
  ['>'] = function(a, b)
    return a > b
  end,
  ['<>'] = function(a, b)
    return a ~= b
  end,
}

---Parses a pattern from the beginning of an input using Lua's pattern syntax
---@param input string
---@param pattern string
---@return string?, string
local function parse_pattern(input, pattern)
  local value = input:match('^' .. pattern)
  if value then
    return value, input:sub(#value + 1)
  else
    return nil, input
  end
end

---Parses the first of a sequence of patterns
---@param input string The input to parse
---@param ... string The patterns to accept
---@return string?, string
local function parse_pattern_choice(input, ...)
  for _, pattern in ipairs({ ... }) do
    local value, remaining = parse_pattern(input, pattern)
    if value then
      return value, remaining
    end
  end

  return nil, input
end

---@generic T
---@param input string
---@param item_parser fun(input: string): (T?, string)
---@param delimiter_pattern string
---@return (T[])?, string
local function parse_delimited_sequence(input, item_parser, delimiter_pattern)
  local sequence, item, delimiter = {}, nil, nil
  local original_input = input

  -- Parse the first item
  item, input = item_parser(input)
  if not item then
    return sequence, input
  end
  table.insert(sequence, item)

  -- Continue parsing items while there's a trailing delimiter
  delimiter, input = parse_pattern(input, delimiter_pattern)
  while delimiter do
    item, input = item_parser(input)
    if not item then
      return nil, original_input
    end

    table.insert(sequence, item)

    delimiter, input = parse_pattern(input, delimiter_pattern)
  end

  return sequence, input
end

---@param term string
---@return OrgSearch
function Search:new(term)
  local search, remaining = self:parse_tags_and_properties(term)
  search.todo_search = TodoMatch:parse(remaining)
  return search
end

---@param item OrgSearchable
---@return boolean
function Search:check(item)
  local ors_match = #self.or_items == 0
  for _, or_item in ipairs(self.or_items) do
    if or_item:match(item) then
      ors_match = true
      break
    end
  end

  local todos_match
  if self.todo_search then
    todos_match = self.todo_search:match(item)
  else
    todos_match = true
  end

  return ors_match and todos_match
end

---Extract all tags being searched from the query
---@return string[]
function Search:get_search_tags()
  local tags = {}
  for _, or_item in ipairs(self.or_items) do
    for _, and_item in ipairs(or_item.and_items) do
      for _, matchable in ipairs(and_item.contains) do
        -- Check if it's a tag match (TagMatch has 'value' field)
        if matchable.value and not matchable.name then
          table.insert(tags, matchable.value)
        end
      end
    end
  end
  return tags
end

---@param term string
---@param literal_values? table<string, string> Agenda names indexed by lowercase spelling
---@return OrgSearch, string remaining
function Search:parse_tags_and_properties(term, literal_values)
  local or_items, remaining = parse_delimited_sequence(term, function(input)
    return OrItem:parse(input, literal_values)
  end, '%|')
  return setmetatable({ term = term, expressions = {}, or_items = or_items or {} }, self), remaining
end

---@private
---@return OrgOrItem
function OrItem:_new()
  ---@type OrgOrItem
  local or_item = {
    and_items = {},
  }

  setmetatable(or_item, OrItem)
  return or_item
end

---@param input string
---@param literal_values? table<string, string>
---@return OrgOrItem?, string
function OrItem:parse(input, literal_values)
  ---@type OrgAndItem[]?
  local and_items
  local original_input = input

  and_items, input = parse_delimited_sequence(input, function(i)
    return AndItem:parse(i, literal_values)
  end, '%&')

  if not and_items then
    return nil, original_input
  end

  local or_item = OrItem:_new()
  or_item.and_items = and_items

  return or_item, input
end

---Verifies that each AndItem contained within the OrItem matches
---@param item OrgSearchable
---@return boolean
function OrItem:match(item)
  for _, and_item in ipairs(self.and_items) do
    if not and_item:match(item) then
      return false
    end
  end

  return true
end

---@private
---@return OrgAndItem
function AndItem:_new()
  ---@type OrgAndItem
  local and_item = {
    contains = {},
    excludes = {},
  }

  setmetatable(and_item, AndItem)
  return and_item
end

---@param input string
---@param agenda_filter boolean
---@return OrgTagMatch|OrgPropertyRegexMatch|nil, string
local function parse_regex(input, agenda_filter)
  local scope, start = input:match('^([^%-%+=<>&|/~"]*)~"()')
  if not scope or (scope == '' and not agenda_filter) then
    return nil, input
  end
  scope = scope:lower()

  local pos = start
  while pos <= #input do
    local char = input:sub(pos, pos)
    if char == '"' then
      local pattern = input:sub(start, pos - 1)
      if not vim.startswith(pattern, [[\C]]) then
        pattern = [[\c]] .. pattern
      end
      local regex = vim.regex(pattern)
      local remaining = input:sub(pos + 1)
      if scope == '' or scope == 'tag' or (agenda_filter and scope == 'category') then
        return setmetatable({ regex = regex, scope = scope ~= '' and scope or nil }, TagMatch), remaining
      end
      return setmetatable({ regex = regex, name = scope }, PropertyRegexMatch), remaining
    end
    -- Keep Vim escapes intact, including an escaped quote inside the regexp.
    pos = pos + (char == '\\' and 2 or 1)
  end
  error('Missing closing quote in search regexp', 0)
end

---@param input string
---@param literal_values? table<string, string>
---@return OrgAndItem?, string
function AndItem:parse(input, literal_values)
  ---@type OrgAndItem
  local and_item = AndItem:_new()
  ---@type string?
  local operator
  local original_input = input

  operator, input = parse_pattern(input, '[%+%-]?')

  -- A '+' operator is implied if none is present
  if operator == '' then
    operator = '+'
  end

  while operator do
    ---@type OrgMatchable?
    local matchable

    matchable, input = parse_regex(input, literal_values ~= nil)
    if not matchable then
      matchable, input = PropertyMatch:parse(input, literal_values ~= nil)
    end

    if not matchable then
      matchable, input = TagMatch:parse(input, literal_values)
      if not matchable then
        return nil, original_input
      end
    end

    if operator == '+' then
      table.insert(and_item.contains, matchable)
    elseif operator == '-' then
      table.insert(and_item.excludes, matchable)
    else
      -- This should never happen if I wrote the operator pattern correctly
    end

    -- Attempt to parse the next operator
    operator, input = parse_pattern(input, '[%+%-]')
  end

  return and_item, input
end

---@param item OrgSearchable
---@return boolean
function AndItem:match(item)
  for _, c in ipairs(self.contains) do
    if not c:match(item) then
      return false
    end
  end

  for _, e in ipairs(self.excludes) do
    if e:match(item) then
      return false
    end
  end

  return true
end

---@private
---@param tag string
---@param ignore_case? boolean
---@return OrgTagMatch
function TagMatch:_new(tag, ignore_case)
  ---@type OrgTagMatch
  local tag_match = { value = tag, folded_value = ignore_case and vim.fn.tolower(tag) or nil }
  setmetatable(tag_match, TagMatch)

  return tag_match
end

---@param input string
---@param literal_values? table<string, string>
---@return OrgTagMatch?, string
function TagMatch:parse(input, literal_values)
  if literal_values then
    if input ~= '' and literal_values[vim.fn.tolower(input)] then
      return self:_new(input, true), ''
    end
    -- Prefer the longest complete name before a filter operator or title regexp.
    local literal
    for boundary in input:gmatch('()[+%-&|/]') do
      local name = input:sub(1, boundary - 1)
      if name ~= '' and literal_values[vim.fn.tolower(name)] then
        literal = name
      end
    end
    if literal then
      return self:_new(literal, true), input:sub(#literal + 1)
    end
  end

  local tag
  tag, input = parse_pattern(input, '[\128-\255%w_%%@#]+')
  if not tag then
    return nil, input
  end

  return self:_new(tag, literal_values ~= nil), input
end

---@private
---@param name string
function TagMatch:_matches_name(name)
  if self.regex then
    return self.regex:match_str(name) ~= nil
  end
  return name == self.value or (self.folded_value ~= nil and vim.fn.tolower(name) == self.folded_value)
end

---@param item OrgSearchable
---@return boolean
function TagMatch:match(item)
  if self.scope ~= 'tag' and item.category and self:_matches_name(item.category) then
    return true
  end
  if self.scope == 'category' then
    return false
  end
  local item_tags = item.tags
  if type(item_tags) == 'string' then
    return self:_matches_name(item_tags)
  end

  for _, tag in ipairs(item_tags) do
    if self:_matches_name(tag) then
      return true
    end
  end

  return false
end

---@param input string
---@param agenda_filter? boolean
---@return OrgPropertyMatch?, string
function PropertyMatch:parse(input, agenda_filter)
  ---@type string?, OrgPropertyMatchOperator?
  local name, operator, string_str, number_str, date_str
  local original_input = input

  -- Stop at an OR or slash before looking for a comparison in the next term.
  name, input = parse_pattern(input, '([^%-%+=<>&|/]+)[=<>]+')
  if not name then
    return nil, original_input
  end
  name = name:lower()

  operator, input = self:_parse_operator(input)
  if not operator then
    return nil, original_input
  end

  -- Number property
  number_str, input = parse_pattern(input, '%d+')
  if number_str then
    local number = tonumber(number_str) --[[@as number]]
    return PropertyNumberMatch:new(name, operator, number), input
  end

  -- Date property
  date_str, input = parse_pattern(input, '"<[^>]+>"')
  if date_str then
    date_str = date_str:sub(2, -2)
    ---@type string?, OrgDate?
    local date_content, date_value
    if date_str == '<today>' then
      date_value = Date.today()
    elseif date_str == '<tomorrow>' then
      date_value = Date.tomorrow()
    else
      -- Parse relative formats (e.g. <+1d>) as well as absolute
      date_content = date_str:match('^<([%+%-]%d+[dmyhwM])>$')
      if date_content then
        date_value = Date.today()
        date_value = date_value:adjust(date_content)
      else
        date_content = date_str:match('^<([^>]+)>$')
        if date_content then
          date_value = Date.from_string(date_content)
        end
      end
    end

    ---@type OrgDate?
    if date_value then
      return PropertyDateMatch:new(name, operator, date_value), input
    else
      -- It could be a string query so reset the parse input
      input = date_str .. input
    end
  end

  -- String property
  string_str, input = parse_pattern(input, '"[^"]+"')
  if string_str then
    ---@type string
    local unquote_string = string_str:match('^"([^"]+)"$')
    return PropertyStringMatch:new(name, operator, unquote_string, agenda_filter and name == 'category'), input
  end

  return nil, original_input
end

---@private
---Parses one of the comparison operators (=, <>, <, <=, >, >=)
---@param input string
---@return OrgPropertyMatchOperator, string
function PropertyMatch:_parse_operator(input)
  return parse_pattern_choice(input, '%=', '%<%>', '%<%=', '%<', '%>%=', '%>') --[[@as OrgPropertyMatchOperator]]
end

---@param item OrgSearchable
---@return boolean
function PropertyRegexMatch:match(item)
  local value = item.props[self.name]
  return value ~= nil and self.regex:match_str(tostring(value)) ~= nil
end

---Constructs a PropertyNumberMatch
---@param name string
---@param operator OrgPropertyMatchOperator
---@param value number
---@return OrgPropertyNumberMatch
function PropertyNumberMatch:new(name, operator, value)
  ---@type OrgPropertyNumberMatch
  local number_match = {
    name = name,
    operator = operator,
    value = value,
  }

  setmetatable(number_match, PropertyNumberMatch)

  return number_match
end

---@param item OrgSearchable
---@return boolean
function PropertyNumberMatch:match(item)
  local item_str_value = item.props[self.name]

  -- If the property in question is not a number, it's not a match
  local item_num_value = tonumber(item_str_value)
  if not item_num_value then
    return false
  end

  return OPERATORS[self.operator](item_num_value, self.value)
end

---@param name string
---@param operator OrgPropertyMatchOperator
---@param value OrgDate
---@return OrgPropertyDateMatch
function PropertyDateMatch:new(name, operator, value)
  ---@type OrgPropertyDateMatch
  local date_match = {
    name = name,
    operator = operator,
    value = value,
  }

  setmetatable(date_match, PropertyDateMatch)
  return date_match
end

---@param item OrgSearchable
---@return boolean
function PropertyDateMatch:match(item)
  local item_value = item.props[self.name]

  -- If the property is missing, then it's not a match
  if not item_value then
    return false
  end

  -- Extract the content between the braces/brackets
  local date_content = item_value:match('^[<%[]([^>%]]+)[>%]]$')
  if not date_content then
    return false
  end

  ---@type OrgDate?
  local item_date = Date.from_string(date_content)
  if not item_date then
    return false
  end

  return OPERATORS[self.operator](item_date, self.value)
end

---@param name string
---@param operator OrgPropertyMatchOperator
---@param value string
---@param ignore_case? boolean
---@return OrgPropertyStringMatch
function PropertyStringMatch:new(name, operator, value, ignore_case)
  ---@type OrgPropertyStringMatch
  local string_match = {
    name = name,
    operator = operator,
    value = value,
    folded_value = ignore_case and vim.fn.tolower(value) or nil,
  }

  setmetatable(string_match, PropertyStringMatch)

  return string_match
end

---@param item OrgSearchable
---@return boolean
function PropertyStringMatch:match(item)
  local item_value = item.props[self.name] or ''
  if self.folded_value then
    return OPERATORS[self.operator](vim.fn.tolower(item_value), self.folded_value)
  end
  return OPERATORS[self.operator](item_value, self.value)
end

---@private
---@return OrgTodoMatch
function TodoMatch:_new()
  local todo_match = {
    orItems = {},
  }

  setmetatable(todo_match, TodoMatch)

  return todo_match
end

---@param input string
---@return OrgTodoMatch?, string
function TodoMatch:parse(input)
  local original_input = input

  -- Parse the '/' or '/!' prefix that indicates a TodoMatch
  ---@type string?
  local prefix
  prefix, input = parse_pattern(input, '%/[%!]?')
  if not prefix then
    return nil, original_input
  end

  -- Parse a whitelist of keywords
  --- @type string[]?
  local orItems
  orItems, input = parse_delimited_sequence(input, function(i)
    ---@type string?
    local operator
    operator, i = parse_pattern(i, '[%+%-]?')

    if operator == '' then
      operator = '+'
    end

    local andItems = {}

    while operator do
      ---@type string?
      local value
      value, i = parse_pattern(i, '%w+')
      if not value then
        break
      end
      table.insert(andItems, {
        operator = operator,
        value = value,
      })

      operator, i = parse_pattern(i, '[%+%-]')
    end

    return andItems, i
  end, '%|')

  if not orItems or #orItems == 0 then
    return nil, original_input
  end

  local todo_match = TodoMatch:_new()
  todo_match.orItems = orItems
  return todo_match, input
end

---@param item OrgSearchable
---@return boolean
function TodoMatch:match(item)
  local item_todo = item.todo

  for _, orItem in ipairs(self.orItems) do
    local validItems = true
    for _, andItem in ipairs(orItem) do
      if andItem.operator == '-' and item_todo == andItem.value then
        validItems = false
        break
      elseif andItem.operator == '+' and item_todo ~= andItem.value then
        validItems = false
        break
      end
    end

    if validItems then
      return true
    end
  end

  return false
end

return Search
