local Headline = require('orgmode.files.headline')
local utils = require('orgmode.utils')
local Range = require('orgmode.files.elements.range')

---@class OrgFileHeadline:OrgHeadline
---@field file OrgFile
---@field is_file_level boolean
local FileHeadline = {}
FileHeadline.__index = FileHeadline

---Create a virtual headline representing the file itself
---@param file OrgFile
---@return OrgFileHeadline
function FileHeadline:new(file)
  local filetags = file:get_filetags()
  local disable_filter = file:get_disable_filetags_filter()
  local title = file:get_directive('title') or vim.fn.fnamemodify(file.filename, ':t:r')
  local category = file:get_category() or title

  -- Create virtual headline data
  local data = {
    file = file,
    is_file_level = true,
    _virtual_tags = filetags,
    _virtual_title = title,
    _virtual_category = category,
    _virtual_level = 0,
    _virtual_priority = nil,
    _virtual_todo = nil,
    _disable_filetags_filter = disable_filter,
  }

  setmetatable(data, self)
  return data
end

---Check if this file-level headline should be filtered for a given search query
---@param search_tags string[] Tags being searched in the query
---@return boolean True if should be filtered out (not shown)
function FileHeadline:should_filter_filetags(search_tags)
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

---Override get_own_tags to return FILETAGS
---@return string[], nil
function FileHeadline:get_own_tags()
  return self._virtual_tags, nil
end

---Override get_tags to return FILETAGS (no inheritance for file level)
---@return string[], nil
function FileHeadline:get_tags()
  return self._virtual_tags, nil
end

---Override get_title
---@return string
function FileHeadline:get_title()
  return self._virtual_title
end

---Override get_category
---@return string
function FileHeadline:get_category()
  return self._virtual_category
end

---Override get_level (level 0 means file level)
---@return number
function FileHeadline:get_level()
  return self._virtual_level
end

---Override get_priority
---@return string | nil
function FileHeadline:get_priority()
  return self._virtual_priority
end

FileHeadline.get_priority_sort_value = Headline.get_priority_sort_value

---Override get_todo
---@return string | nil
function FileHeadline:get_todo()
  return self._virtual_todo
end

---Override is_todo
---@return boolean
function FileHeadline:is_todo()
  return false
end

---Override is_done
---@return boolean
function FileHeadline:is_done()
  return false
end

---Override is_archived
---@return boolean
function FileHeadline:is_archived()
  return false
end

---Override is_clocked_in
---@return boolean
function FileHeadline:is_clocked_in()
  return false
end

---Override get_own_properties
---@return table<string, string>, nil
function FileHeadline:get_own_properties()
  return {}, nil
end

---Override get_properties
---@return table<string, string>, nil
function FileHeadline:get_properties()
  return {}, nil
end

---Override get_deadline_date
---@return OrgDate | nil
function FileHeadline:get_deadline_date()
  return nil
end

---Override get_scheduled_date
---@return OrgDate | nil
function FileHeadline:get_scheduled_date()
  return nil
end

---Override get_closed_date
---@return OrgDate | nil
function FileHeadline:get_closed_date()
  return nil
end

---Override get_all_dates
---@return OrgDate[]
function FileHeadline:get_all_dates()
  return {}
end

---Override get_valid_dates_for_agenda
---@return OrgDate[]
function FileHeadline:get_valid_dates_for_agenda()
  return {}
end

---Override has_tag
---@param tag string
---@return boolean
function FileHeadline:has_tag(tag)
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
function FileHeadline:tags_to_string(sorted)
  return utils.tags_to_string(self._virtual_tags, sorted)
end

---Override get_filename
---@return string
function FileHeadline:get_filename()
  return self.file.filename
end

---Override matches_category (inherited from Headline)
---@param category string
---@return boolean
function FileHeadline:matches_category(category)
  return tostring(self:get_category()):match(category) ~= nil
end

---Build search props (empty for file-level)
---@return table
function FileHeadline:build_search_props()
  return {}
end

---Override get_range (file-level headlines start at line 1)
---@return OrgRange
function FileHeadline:get_range()
  return Range:new({ start_line = 1, end_line = 1 })
end

return FileHeadline
