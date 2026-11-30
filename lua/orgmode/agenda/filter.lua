---@class OrgAgendaFilter
---@field value string
---@field available_values table<string, boolean>
---@field types? ('tags' | 'categories')[]
---@field values table[]
---@field term string
---@field parsed boolean
---@field _search OrgSearch?
local AgendaFilter = {}
local Search = require('orgmode.files.elements.search')

---@param opts? { types?: ('tags' | 'categories')[] }
---@return OrgAgendaFilter
function AgendaFilter:new(opts)
  opts = opts or {}
  local data = {
    value = '',
    available_values = {},
    values = {},
    term = '',
    types = opts.types or { 'tags', 'categories' },
    parsed = false,
    _search = nil,
  }
  setmetatable(data, self)
  self.__index = self
  return data
end

---@return boolean
function AgendaFilter:should_filter()
  return vim.trim(self.value) ~= ''
end

---@param headline OrgHeadline
---@return boolean
function AgendaFilter:matches(headline)
  if not self:should_filter() then
    return true
  end

  if self._search and self._search ~= false then
    return self:_match_search(headline)
  end

  return self:_match_simple(headline)
end

---@private
---@param headline OrgHeadline
---@return boolean
function AgendaFilter:_match_search(headline)
  local term_match = true
  if vim.trim(self.term) ~= '' then
    local rgx = vim.regex(self.term) --[[@as vim.regex]]
    -- For file-level headlines, also match against filename and category
    if headline.is_file_level then
      local title_match = rgx:match_str(headline:get_title()) and true or false
      local category_match = rgx:match_str(headline:get_category()) and true or false
      local filename_match = rgx:match_str(headline:get_filename()) and true or false
      term_match = title_match or category_match or filename_match
    else
      term_match = rgx:match_str(headline:get_title()) and true or false
    end
  end

  local category = headline:get_category()
  local search_match = self._search:check({
    props = vim.tbl_extend('keep', headline:get_own_properties(), {
      category = category,
      priority = headline:get_priority(),
      todo = headline:get_todo() or '',
      level = headline:get_level(),
    }),
    tags = vim.tbl_contains(self.types, 'tags') and headline:get_tags() or {},
    category = vim.tbl_contains(self.types, 'categories') and category or nil,
    todo = headline:get_todo() or '',
  })

  return search_match and term_match
end

---@private
---@param headline OrgHeadline
---@return boolean
function AgendaFilter:_match_simple(headline)
  local term_match = vim.trim(self.term) == ''
  local values_match_empty = #self.values == 0

  if not term_match then
    local rgx = vim.regex(self.term) --[[@as vim.regex]]
    term_match = rgx:match_str(headline:get_title()) and true or false
  end

  if values_match_empty then
    return term_match
  end

  return self:_match(headline) and term_match
end

---@private
---@param headline OrgHeadline
---@return boolean
function AgendaFilter:_match(headline)
  local filters = {}
  if vim.tbl_contains(self.types, 'tags') then
    table.insert(filters, function(tag)
      return headline:has_tag(tag)
    end)
  end
  if vim.tbl_contains(self.types, 'categories') then
    table.insert(filters, function(category)
      return headline:matches_category(category)
    end)
  end
  for _, value in ipairs(self.values) do
    if value.operator == '-' then
      for _, filter in ipairs(filters) do
        if filter(value.value) then
          return false
        end
      end
    else
      local result = vim.tbl_filter(function(filter)
        return filter(value.value)
      end, filters)
      if #result == 0 then
        return false
      end
    end
  end

  return true
end

---@param filter string
---@param skip_check? boolean do not check if given values exist in the current view
function AgendaFilter:parse(filter, skip_check)
  skip_check = true
  filter = filter or ''
  self.value = filter
  self.values = {}
  self._search = nil
  -- A slash inside a complete category name or quoted property belongs to that value.
  local s, remaining = Search:parse_tags_and_properties(filter, self.available_values)
  local search_term
  while true do
    local start, finish, term = remaining:find('/([^/]*)/?')
    if not start then
      break
    end
    search_term = search_term or term
    filter = filter:sub(1, #filter - #remaining + start - 1) .. remaining:sub(finish + 1)
    s, remaining = Search:parse_tags_and_properties(filter, self.available_values)
  end

  if #s.or_items > 0 then
    self._search = s
    self.term = search_term or ''
    return self
  end

  -- Fallback to simple tag/category matching
  for operator, tag_cat in string.gmatch(filter, '([%+%-]*)([^%-%+]+)') do
    local val = vim.trim(tag_cat)
    if val ~= '' then
      if self.available_values[val] or skip_check then
        table.insert(self.values, { operator = operator, value = val })
      end
    end
  end
  self.term = search_term or ''
  return self
end

function AgendaFilter:reset()
  self.value = ''
  self.term = ''
  self.parsed = false
  self._search = nil
end

---@param agenda_views OrgAgendaViewType[]
function AgendaFilter:parse_available_filters(agenda_views)
  if self.parsed then
    return
  end
  local values = {}
  for _, agenda_view in ipairs(agenda_views) do
    for _, line in ipairs(agenda_view:get_lines()) do
      if line.headline then
        if vim.tbl_contains(self.types, 'categories') then
          values[line.headline:get_category()] = true
        end
        if vim.tbl_contains(self.types, 'tags') then
          for _, tag in ipairs(line.headline:get_tags()) do
            values[tag] = true
          end
        end
      end
    end
  end
  self.available_values = values
  self.parsed = true
end

---@return string[]
function AgendaFilter:get_completion_list()
  return vim.tbl_keys(self.available_values)
end

return AgendaFilter
