local Headline = require('orgmode.files.headline')
local utils = require('orgmode.utils')
local Range = require('orgmode.files.elements.range')

---@class OrgIndexedFileHeadline:OrgHeadline
---@field _file_data table
---@field _filename string
---@field is_file_level boolean
local IndexedFileHeadline = {}

IndexedFileHeadline.__index = function(tbl, key)
  local method = rawget(IndexedFileHeadline, key)
  if method then
    return method
  end
  if key == 'file' then
    return tbl:get_file()
  end
  return nil
end

---Create a virtual headline representing the file itself from index data
---@param file_data table Data from index (contains filetags, category, etc.)
---@param filename string
---@return OrgIndexedFileHeadline
function IndexedFileHeadline:new(file_data, filename)
  local data = {
    _file_data = file_data,
    _filename = filename,
    is_file_level = true,
    _virtual_tags = file_data.filetags or {},
    _virtual_title = file_data.title or vim.fn.fnamemodify(filename, ':t:r'),
    _virtual_category = file_data.category or vim.fn.fnamemodify(filename, ':t:r'),
    _virtual_level = 0,
    _virtual_priority = nil,
    _virtual_todo = nil,
    _file_proxy = nil,
    _disable_filetags_filter = file_data.disable_filetags_filter,
  }

  setmetatable(data, self)
  return data
end

---Check if this file-level headline should be filtered for a given search query
---@param search_tags string[] Tags being searched in the query
---@return boolean True if should be filtered out (not shown)
function IndexedFileHeadline:should_filter_filetags(search_tags)
  local disable_list = self._disable_filetags_filter
  if not disable_list then
    return false -- No disable directive, show normally
  end

  if #disable_list == 0 then
    -- Empty disable list, filter all filetags
    return true
  end

  -- Check if any searched tag is in the disable list
  for _, search_tag in ipairs(search_tags) do
    if vim.tbl_contains(disable_list, search_tag) then
      return true
    end
  end

  return false
end

---Get file proxy object for sorting strategy compatibility
---@return table
function IndexedFileHeadline:get_file()
  local proxy = rawget(self, '_file_proxy')
  if proxy then
    return proxy
  end
  local file_data = rawget(self, '_file_data')
  proxy = {
    index = file_data._index or 0,
    filename = rawget(self, '_filename'),
    get_category = function()
      return file_data.category or ''
    end,
  }
  rawset(self, '_file_proxy', proxy)
  return proxy
end

---Override get_own_tags to return FILETAGS
---@return string[], nil
function IndexedFileHeadline:get_own_tags()
  return self._virtual_tags, nil
end

---Override get_tags to return FILETAGS (no inheritance for file level)
---@return string[], nil
function IndexedFileHeadline:get_tags()
  return self._virtual_tags, nil
end

---Override get_title
---@return string
function IndexedFileHeadline:get_title()
  return self._virtual_title
end

---Override get_category
---@return string
function IndexedFileHeadline:get_category()
  return self._virtual_category
end

---Override get_level (level 0 means file level)
---@return number
function IndexedFileHeadline:get_level()
  return self._virtual_level
end

---Override get_priority
---@return string | nil
function IndexedFileHeadline:get_priority()
  return self._virtual_priority
end

IndexedFileHeadline.get_priority_sort_value = Headline.get_priority_sort_value

---Override get_todo
---@return string | nil
function IndexedFileHeadline:get_todo()
  return self._virtual_todo
end

---Override is_todo
---@return boolean
function IndexedFileHeadline:is_todo()
  return false
end

---Override is_done
---@return boolean
function IndexedFileHeadline:is_done()
  return false
end

---Override is_archived
---@return boolean
function IndexedFileHeadline:is_archived()
  return false
end

---Override is_clocked_in
---@return boolean
function IndexedFileHeadline:is_clocked_in()
  return false
end

---Override get_own_properties
---@return table<string, string>, nil
function IndexedFileHeadline:get_own_properties()
  return {}, nil
end

---Override get_properties
---@return table<string, string>, nil
function IndexedFileHeadline:get_properties()
  return {}, nil
end

---Override get_deadline_date
---@return OrgDate | nil
function IndexedFileHeadline:get_deadline_date()
  return nil
end

---Override get_scheduled_date
---@return OrgDate | nil
function IndexedFileHeadline:get_scheduled_date()
  return nil
end

---Override get_closed_date
---@return OrgDate | nil
function IndexedFileHeadline:get_closed_date()
  return nil
end

---Override get_all_dates
---@return OrgDate[]
function IndexedFileHeadline:get_all_dates()
  return {}
end

---Override get_valid_dates_for_agenda
---@return OrgDate[]
function IndexedFileHeadline:get_valid_dates_for_agenda()
  return {}
end

---Override has_tag
---@param tag string
---@return boolean
function IndexedFileHeadline:has_tag(tag)
  for _, t in ipairs(self._virtual_tags) do
    if t == tag then
      return true
    end
  end
  return false
end

---Override tags_to_string
---@param sorted? boolean
---@return string
function IndexedFileHeadline:tags_to_string(sorted)
  return utils.tags_to_string(self._virtual_tags, sorted)
end

---Override get_filename
---@return string
function IndexedFileHeadline:get_filename()
  return self._filename
end

---Build search props (empty for file-level)
---@return table
function IndexedFileHeadline:build_search_props()
  return {}
end

---Override get_range (file-level headlines start at line 1)
---@return OrgRange
function IndexedFileHeadline:get_range()
  return Range:new({ start_line = 1, end_line = 1 })
end

return IndexedFileHeadline
