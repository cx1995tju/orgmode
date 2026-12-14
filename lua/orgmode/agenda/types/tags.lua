---@diagnostic disable: inject-field
local Date = require('orgmode.objects.date')
local config = require('orgmode.config')
local utils = require('orgmode.utils')
local Search = require('orgmode.files.elements.search')
local OrgAgendaTodosType = require('orgmode.agenda.types.todo')
local Input = require('orgmode.ui.input')
local FileHeadline = require('orgmode.files.file_headline')

---@alias OrgAgendaTodoIgnoreDeadlinesTypes 'all' | 'near' | 'far' | 'past' | 'future'
---@alias OrgAgendaTodoIgnoreScheduledTypes 'all' | 'past' | 'future'

---@class OrgAgendaTagsTypeOpts:OrgAgendaTodosTypeOpts
---@field match_query? string
---@field todo_ignore_deadlines OrgAgendaTodoIgnoreDeadlinesTypes
---@field todo_ignore_scheduled OrgAgendaTodoIgnoreScheduledTypes

---@class OrgAgendaTagsType:OrgAgendaTodosType
---@field match_query string
---@field todo_ignore_deadlines OrgAgendaTodoIgnoreDeadlinesTypes
---@field todo_ignore_scheduled OrgAgendaTodoIgnoreScheduledTypes
local OrgAgendaTagsType = {}
OrgAgendaTagsType.__index = OrgAgendaTagsType

---@param opts OrgAgendaTagsTypeOpts
function OrgAgendaTagsType:new(opts)
  opts.todo_only = opts.todo_only or false
  opts.sorting_strategy = opts.sorting_strategy or vim.tbl_get(config.org_agenda_sorting_strategy, 'tags') or {}
  if not opts.id then
    opts.subheader = 'Press "r" to update search'
  end
  setmetatable(self, { __index = OrgAgendaTodosType })
  local obj = OrgAgendaTodosType:new(opts)
  setmetatable(obj, self)
  obj.match_query = opts.match_query or ''
  obj.todo_ignore_deadlines = opts.todo_ignore_deadlines
  obj.todo_ignore_scheduled = opts.todo_ignore_scheduled
  return obj
end

function OrgAgendaTagsType:_get_header()
  if self.header then
    return self.header
  end

  return 'Headlines with TAGS match: ' .. (self.match_query or '')
end

function OrgAgendaTagsType:prepare()
  if self.id or self.match_query and self.match_query ~= '' then
    return self
  end

  return self:get_tags()
end

function OrgAgendaTagsType:get_file_headlines(file)
  -- Cache search object to avoid re-parsing same query for every file
  -- Re-create if query changed (e.g., user refreshed with new search)
  if not self._cached_search or self._cached_search.term ~= self.match_query then
    self._cached_search = Search:new(self.match_query)
  end

  local headlines = {}

  -- Add file-level headline (virtual headline representing FILETAGS)
  local file_headline = FileHeadline:new(file)
  if self:_headline_matches(file_headline) then
    table.insert(headlines, file_headline)
  end

  -- Add regular headlines from the file
  local regular_headlines = file:apply_search(self._cached_search, self.todo_only)
  local search_tags = self._cached_search:get_search_tags()
  regular_headlines = vim.tbl_filter(function(headline)
    return not headline:should_filter_tags(search_tags)
  end, regular_headlines)

  -- Apply deadline and scheduled filters
  if self.todo_ignore_deadlines then
    regular_headlines = vim.tbl_filter(function(headline) ---@cast headline OrgHeadline
      local deadline_date = headline:get_deadline_date()
      if not deadline_date then
        return true
      end
      if self.todo_ignore_deadlines == 'all' then
        return false
      end
      if self.todo_ignore_deadlines == 'near' then
        local diff = deadline_date:diff(Date.now(), 'day')
        return diff > config.org_deadline_warning_days
      end
      if self.todo_ignore_deadlines == 'far' then
        local diff = deadline_date:diff(Date.now(), 'day')
        return diff <= config.org_deadline_warning_days
      end
      if self.todo_ignore_deadlines == 'past' then
        return not deadline_date:is_same_or_before(Date.today(), 'day')
      end
      if self.todo_ignore_deadlines == 'future' then
        return not deadline_date:is_after(Date.today(), 'day')
      end
      return true
    end, regular_headlines)
  end
  if self.todo_ignore_scheduled then
    regular_headlines = vim.tbl_filter(function(headline) ---@cast headline OrgHeadline
      local scheduled_date = headline:get_scheduled_date()
      if not scheduled_date then
        return true
      end
      if self.todo_ignore_scheduled == 'all' then
        return false
      end
      if self.todo_ignore_scheduled == 'past' then
        return scheduled_date:is_same_or_before(Date.today(), 'day')
      end
      if self.todo_ignore_scheduled == 'future' then
        return scheduled_date:is_after(Date.today(), 'day')
      end
      return true
    end, regular_headlines)
  end

  -- Append regular headlines to result
  utils.concat(headlines, regular_headlines, true)

  return headlines
end

---@private
---@param headline OrgHeadline | OrgFileHeadline
---@return boolean
function OrgAgendaTagsType:_headline_matches(headline)
  -- Skip archived check for file-level headlines
  if not headline.is_file_level and headline:is_archived() then
    return false
  end

  -- Skip todo-only check for file-level headlines
  if self.todo_only and not headline.is_file_level and not headline:is_todo() then
    return false
  end

  -- Check search query
  if self._cached_search then
    -- For file-level headlines, check if filetags should be filtered
    if headline.is_file_level and headline.should_filter_filetags then
      local search_tags = self._cached_search:get_search_tags()
      if headline:should_filter_filetags(search_tags) then
        return false
      end
    end

    -- For regular headlines, check if headline tags should be filtered
    if not headline.is_file_level and headline.should_filter_tags then
      local search_tags = self._cached_search:get_search_tags()
      if headline:should_filter_tags(search_tags) then
        return false
      end
    end

    local ok = self._cached_search:check({
      props = headline.is_file_level and {} or headline:build_search_props(),
      tags = headline:get_tags(),
      todo = headline:get_todo() or '',
    })
    if not ok then
      return false
    end
  end

  return true
end

function OrgAgendaTagsType:get_tags()
  return Input.open('Match: ', self.match_query or '', function(arg_lead)
    return utils.prompt_autocomplete(arg_lead, self.files:get_tags())
  end):next(function(tags)
    if not tags then
      return false
    end
    if vim.trim(tags) == '' then
      utils.echo_warning('Invalid tag.')
      return false
    end
    self.match_query = tags
    return self
  end)
end

function OrgAgendaTagsType:redraw()
  -- Skip prompt for custom views
  if self.id then
    return self
  end
  return self:get_tags()
end

---@param headline OrgIndexedHeadline
---@return boolean
function OrgAgendaTagsType:_index_headline_matches(headline)
  if headline:is_archived() then
    return false
  end
  if self.todo_only and not headline:is_todo() then
    return false
  end

  if not self._cached_search or self._cached_search.term ~= self.match_query then
    self._cached_search = Search:new(self.match_query)
  end

  if self._cached_search then
    -- Check if headline tags should be filtered (for indexed headlines)
    if headline.should_filter_tags then
      local search_tags = self._cached_search:get_search_tags()
      if headline:should_filter_tags(search_tags) then
        return false
      end
    end

    local ok = self._cached_search:check({
      props = headline:build_search_props(),
      tags = headline:get_tags(),
      todo = headline:get_todo() or '',
    })
    if not ok then
      return false
    end
  end

  if not self:_matches_filters(headline) then
    return false
  end

  if self.todo_ignore_deadlines then
    local deadline_date = headline:get_deadline_date()
    if deadline_date then
      if self.todo_ignore_deadlines == 'all' then
        return false
      end
      if self.todo_ignore_deadlines == 'near' then
        local diff = deadline_date:diff(Date.now(), 'day')
        if diff <= config.org_deadline_warning_days then
          return false
        end
      end
      if self.todo_ignore_deadlines == 'far' then
        local diff = deadline_date:diff(Date.now(), 'day')
        if diff > config.org_deadline_warning_days then
          return false
        end
      end
      if self.todo_ignore_deadlines == 'past' then
        if deadline_date:is_same_or_before(Date.today(), 'day') then
          return false
        end
      end
      if self.todo_ignore_deadlines == 'future' then
        if deadline_date:is_after(Date.today(), 'day') then
          return false
        end
      end
    end
  end

  if self.todo_ignore_scheduled then
    local scheduled_date = headline:get_scheduled_date()
    if scheduled_date then
      if self.todo_ignore_scheduled == 'all' then
        return false
      end
      if self.todo_ignore_scheduled == 'past' then
        if scheduled_date:is_same_or_before(Date.today(), 'day') then
          return false
        end
      end
      if self.todo_ignore_scheduled == 'future' then
        if not scheduled_date:is_after(Date.today(), 'day') then
          return false
        end
      end
    end
  end

  return true
end

return OrgAgendaTagsType
