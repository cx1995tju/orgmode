local utils = require('orgmode.utils')

-- An agenda filter can match the source file even when its tags aren't
-- inherited. Keep these extra tags out of the headline and its cached tags.
---@param headline OrgHeadline|OrgIndexedHeadline|OrgFileHeadline|OrgIndexedFileHeadline
---@param include_filetags? boolean
---@return string[]
local function filter_tags(headline, include_filetags)
  local tags = headline:get_tags()
  local data = rawget(headline, '_file_data')
  local filetags, disabled
  if data then
    filetags = data.filetags or {}
    disabled = data.disable_filetags_filter
  else
    filetags = headline.file:get_filetags()
    disabled = headline.file:get_disable_filetags_filter()
  end
  if #filetags == 0 or (not disabled and not include_filetags) then
    return tags
  end

  local file_level = rawget(headline, 'is_file_level')
  if disabled then
    -- A disabled file tag may already be inherited. Keep explicit headline
    -- tags with the same name independently searchable.
    local own = file_level and {} or (data and headline._data.own_tags or headline:get_own_tags())
    local excluded = {}
    for _, name in ipairs(disabled) do
      excluded[vim.fn.tolower(name)] = true
    end
    local function enabled(tag)
      return #disabled > 0 and not excluded[vim.fn.tolower(tag)]
    end
    tags = vim.tbl_filter(function(tag)
      return enabled(tag) or not vim.tbl_contains(filetags, tag) or vim.tbl_contains(own, tag)
    end, tags)
    filetags = vim.tbl_filter(enabled, filetags)
  end
  if include_filetags and not file_level then
    return utils.concat(vim.list_slice(tags), filetags, true)
  end
  return tags
end

return filter_tags
