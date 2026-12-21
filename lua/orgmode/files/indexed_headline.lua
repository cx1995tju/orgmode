local Date = require('orgmode.objects.date')
local Headline = require('orgmode.files.headline')
local Range = require('orgmode.files.elements.range')
local utils = require('orgmode.utils')
local config = require('orgmode.config')

local _dummy_range = Range:new({ start_line = 0, end_line = 0, start_col = 0, end_col = 0 })

---@class OrgIndexedHeadline
---@field _data table
---@field _filename string
---@field _file_data table
---@field _loaded_headline OrgHeadline|nil
local IndexedHeadline = {}

IndexedHeadline.__index = function(tbl, key)
  local method = rawget(IndexedHeadline, key)
  if method then
    return method
  end
  if key == 'file' then
    return tbl:get_file()
  end
  local loaded = tbl:_ensure_loaded()
  if not loaded then
    return nil
  end
  return loaded[key]
end

---@param data table
---@param filename string
---@param file_data table
function IndexedHeadline:new(data, filename, file_data)
  return setmetatable({
    _data = data,
    _filename = filename,
    _file_data = file_data,
    _file_proxy = nil,
    _loaded_headline = nil,
  }, self)
end

function IndexedHeadline:get_file()
  local proxy = rawget(self, '_file_proxy')
  if proxy then
    return proxy
  end
  local file_data = rawget(self, '_file_data')
  proxy = {
    index = file_data._index or 0,
    filename = rawget(self, '_filename'),
    get_category = function()
      return file_data.category
    end,
  }
  rawset(self, '_file_proxy', proxy)
  return proxy
end

function IndexedHeadline:get_todo()
  local kw = config:get_todo_keywords():find(self._data.todo)
  local index = kw and kw.index or nil
  return self._data.todo, nil, self._data.todo_type, index
end

function IndexedHeadline:get_title()
  local offset = self._data.level + 1
  if self._data.todo and self._data.todo ~= '' then
    offset = offset + #self._data.todo + 1
  end
  if self._data.priority and self._data.priority ~= '' then
    offset = offset + 5
  end
  return self._data.title, offset
end

function IndexedHeadline:get_category()
  return self._data.category
end

function IndexedHeadline:get_priority()
  return self._data.priority, nil
end

-- Sorting only needs the indexed priority, not a load of the source file.
IndexedHeadline.get_priority_sort_value = Headline.get_priority_sort_value

function IndexedHeadline:get_level()
  return self._data.level
end

function IndexedHeadline:get_tags()
  if config.org_use_tag_inheritance then
    return self._data.tags
  end
  return self._data.own_tags
end

function IndexedHeadline:get_own_properties()
  -- Match Headline:get_own_properties() without changing the index's uppercase keys.
  local properties = {}
  for name, value in pairs(self._data.properties or {}) do
    properties[name:lower()] = value
  end
  return properties, nil
end

function IndexedHeadline:get_property(name, inherit)
  local val = self._data.properties and self._data.properties[name:upper()]
  if val then
    return val
  end
  if not inherit then
    return nil
  end
  return self:_get_inherited_property(name:upper())
end

---Check if this indexed headline should be filtered for a given search query (for agenda tags view)
---@param search_tags string[] Tags being searched in the query
---@return boolean True if should be filtered out (not shown)
function IndexedHeadline:should_filter_tags(search_tags)
  local prop_value = self:get_property('DISABLE_TAG_FILTER', false)
  if not prop_value then
    return false -- Property not present, show normally
  end

  local prop_lower = prop_value:lower()
  -- If value is empty, 't', or 'true', filter all headline tags
  if prop_lower == '' or prop_lower == 't' or prop_lower == 'true' then
    return true
  end

  -- Otherwise, parse as specific tags to disable
  local disable_list = utils.parse_tags_string(prop_value)

  -- Check if any searched tag is in the disable list
  for _, search_tag in ipairs(search_tags) do
    if vim.tbl_contains(disable_list, search_tag) then
      return true
    end
  end

  return false
end

function IndexedHeadline:is_archived()
  return self._data.archived
end

function IndexedHeadline:is_todo()
  return self._data.todo_type == 'TODO'
end

function IndexedHeadline:is_done()
  return self._data.todo_type == 'DONE'
end

function IndexedHeadline:is_clocked_in()
  return self._data.is_clocked == true
end

function IndexedHeadline:has_tag(tag)
  for _, t in ipairs(self:get_tags()) do
    if t == tag then
      return true
    end
  end
  return false
end

function IndexedHeadline:matches_category(category)
  return tostring(self:get_category()):match(category) ~= nil
end

function IndexedHeadline:tags_to_string(sorted)
  return utils.tags_to_string(self:get_tags(), sorted)
end

function IndexedHeadline:get_deadline_date()
  local raw = self._data.dates and self._data.dates.DEADLINE
  if not raw then
    return nil
  end
  local datestr = raw:match('^<(.*)>$')
  if not datestr then
    return nil
  end
  return Date.from_string(datestr)
end

function IndexedHeadline:get_scheduled_date()
  local raw = self._data.dates and self._data.dates.SCHEDULED
  if not raw then
    return nil
  end
  local datestr = raw:match('^<(.*)>$')
  if not datestr then
    return nil
  end
  return Date.from_string(datestr)
end

function IndexedHeadline:get_closed_date()
  local raw = self._data.dates and self._data.dates.CLOSED
  if not raw then
    return nil
  end
  local datestr = raw:match('^%[(.*)%]$') or raw:match('^<(.*)>$')
  if not datestr then
    return nil
  end
  return Date.from_string(datestr)
end

function IndexedHeadline:get_clock_entries()
  local entries = {}
  for _, clock in ipairs(self._data.clocks or {}) do
    local start = Date.from_string(clock[1])
    local finish = clock[2] and Date.from_string(clock[2])
    if start and (not clock[2] or finish) then
      table.insert(entries, { start_time = start, end_time = finish })
    end
  end
  return entries
end

---@return OrgDate[]
function IndexedHeadline:get_valid_dates_for_agenda()
  local dates = {}
  local d = self._data.dates or {}

  if d.DEADLINE then
    local parsed = Date.from_org_date(d.DEADLINE, { type = 'DEADLINE', range = _dummy_range })
    for _, dt in ipairs(parsed) do
      if dt.active and not dt:is_closed() then
        table.insert(dates, dt)
      end
    end
  end

  if d.SCHEDULED then
    local parsed = Date.from_org_date(d.SCHEDULED, { type = 'SCHEDULED', range = _dummy_range })
    for _, dt in ipairs(parsed) do
      if dt.active and not dt:is_closed() then
        table.insert(dates, dt)
      end
    end
  end

  for _, raw in ipairs(self._data.active_dates or {}) do
    local parsed = Date.from_org_date(raw, { type = 'NONE', range = _dummy_range })
    for _, dt in ipairs(parsed) do
      if dt.active and not dt:is_closed() and not dt:is_obsolete_range_end() then
        table.insert(dates, dt)
        if not dt:is_none() and dt.related_date then
          table.insert(dates, dt:clone({ type = 'NONE' }))
        end
      end
    end
  end

  return dates
end

---@return table
function IndexedHeadline:build_search_props()
  local props = self:get_own_properties()
  props.category = self._data.category
  props.deadline = self._data.dates and self._data.dates.DEADLINE or nil
  props.scheduled = self._data.dates and self._data.dates.SCHEDULED or nil
  props.closed = self._data.dates and self._data.dates.CLOSED or nil
  props.priority = self._data.priority
  props.todo = self._data.todo or ''
  props.level = self._data.level
  return props
end

---@private
function IndexedHeadline:_get_inherited_property(name)
  return nil
end

---@private
function IndexedHeadline:_ensure_loaded()
  local loaded = rawget(self, '_loaded_headline')
  if loaded then
    return loaded
  end
  local org = require('orgmode').instance()
  if not org or not org.files then
    return nil
  end
  local filename = rawget(self, '_filename')
  local orgfile = org.files:load_file_sync(filename)
  if not orgfile then
    return nil
  end
  local data = rawget(self, '_data')
  local target_line = data.line
  for _, hl in ipairs(orgfile:get_headlines()) do
    local start_line = hl:get_range().start_line
    if start_line == target_line then
      -- Copy loaded headline fields so Headline methods work on this instance
      rawset(self, '_loaded_headline', hl)
      rawset(self, 'file', hl.file)
      rawset(self, 'headline', hl.headline)
      return hl
    end
  end
  return nil
end

return IndexedHeadline
