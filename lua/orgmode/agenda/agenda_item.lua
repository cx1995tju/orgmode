local Highlights = require('orgmode.colors.highlights')
local hl_map = Highlights.get_agenda_hl_map()
local config = require('orgmode.config')
local markers = require('orgmode.agenda.markers')
local FUTURE_DEADLINE_AS_WARNING_DAYS = math.floor(config.org_deadline_warning_days / 2)
local function add_padding(datetime)
  if datetime:len() >= 10 then
    return datetime .. ' '
  end
  if config.org_agenda_use_time_grid then
    return datetime .. ' ' .. config.org_agenda_time_grid.time_separator .. ' '
  end
  return datetime .. ' '
end

---@class OrgAgendaItem
---@field date OrgDate
---@field headline_date OrgDate
---@field real_date OrgDate
---@field headline OrgHeadline
---@field is_valid boolean
---@field is_today boolean
---@field is_same_day boolean
---@field is_in_date_range boolean
---@field date_range_days number
---@field label string
---@field actual? {kind: string, label: string}
---@field compact boolean
---@field deadline_note? OrgAgendaLineTokenOpts
---@field todo_initial string
---@field priority_label string
---@field source_name string Full display name before calendar abbreviation
---@field category_label string
---@field todo_hl_group? string
---@field priority_hl_group? string
---@field index number
---@field companion OrgAgendaItem | nil
local AgendaItem = {}

---@param headline_date OrgDate single date in a headline
---@param headline OrgHeadline
---@param date OrgDate date for which item should be rendered
---@param index? number
---@param repeat_count? number Override the configured repeat limit for this view
---@param compact? boolean Use short labels in multi-day overviews
---@return OrgAgendaItem
function AgendaItem:new(headline_date, headline, date, index, repeat_count, compact)
  local opts = {}
  opts.compact = compact or false
  opts.headline_date = headline_date
  opts.real_date = headline_date
  opts.headline = headline
  opts.date = date
  opts.index = index or 1
  opts.is_valid = false
  opts.is_today = date:is_today()
  opts.repeats_on_date = false
  opts.is_same_day = headline_date:is_same_day(date)
  if not opts.is_same_day then
    opts.repeats_on_date = headline_date:repeats_on(date, repeat_count or config:get_repeat_count())
    opts.is_same_day = opts.repeats_on_date
  end
  opts.is_in_date_range = headline_date:is_none() and headline_date:is_in_date_range(date)
  opts.date_range_days = headline_date:get_date_range_days()
  opts.label = ''
  opts.companion = nil
  if opts.repeats_on_date then
    -- The occurrence day is known. Keep its original time and duration.
    if headline_date:get_repeater():match('%d[dw]') then
      opts.real_date = headline_date:set({ year = date.year, month = date.month, day = date.day })
    else
      opts.real_date = headline_date:apply_repeater_until(date)
    end
  end
  setmetatable(opts, self)
  self.__index = self
  opts:_process()
  return opts
end

---@param headline OrgHeadline
function AgendaItem:set_headline(headline)
  self.headline = headline
  if self.companion then
    self.companion.headline = headline
  end
  if self.is_valid then
    self:_generate_data()
  end
end

function AgendaItem:_process()
  if self.is_today then
    self.is_valid = self:_is_valid_for_today()
  else
    self.is_valid = self:_is_valid_for_date()
  end

  if self.is_valid then
    self:_generate_data()
  end
end

function AgendaItem:_generate_data()
  self.label, self.deadline_note = self:_generate_label()
end

-- Keep the source of each row separate from its time. The TODO
-- keyword describes the current headline and can be identical on every row.
---@return string kind
---@return string label
function AgendaItem:calendar_columns()
  if self.actual then
    return self.actual.kind, self.actual.label
  end
  if self.headline_date:is_none() then
    return 'Event', vim.trim(self.label)
  end
  if self.is_same_day and self.real_date:has_time() then
    return self.headline_date:is_deadline() and 'Due' or 'Plan', vim.trim(self:_time_label())
  end
  local scheduled = self.headline_date:is_scheduled() and self or self.companion
  if scheduled then
    local days = scheduled.headline_date:diff(self.date)
    return 'Plan', scheduled.is_same_day and '' or ('%+dd'):format(days)
  end
  local days = self.real_date:diff(self.date)
  if days < 0 then
    return 'Due', ('%dd late'):format(-days)
  end
  return 'Due', days == 0 and '' or ('in %dd'):format(days)
end

function AgendaItem:_is_valid_for_today()
  if not self.headline_date.active or self.headline_date:is_closed() or self.headline_date:is_obsolete_range_end() then
    return false
  end
  if self.headline_date:is_none() then
    return self.is_same_day or self.is_in_date_range
  end

  if self.headline_date:is_deadline() then
    if self.headline:is_done() and config.org_agenda_skip_deadline_if_done then
      return false
    end
    if self.headline_date.is_date_range_end then
      return false
    end
    if self.is_same_day then
      return true
    end
    if self.headline_date:is_before(self.date, 'day') then
      return not self.headline:is_done()
    end
    return not self.headline:is_done()
      and self.date:is_between(self.headline_date:get_adjusted_date(), self.headline_date, 'day')
  end

  if self.headline:is_done() and config.org_agenda_skip_scheduled_if_done then
    return false
  end

  if not self.headline_date:get_negative_adjustment() then
    if self.is_same_day then
      return true
    end
    if self.headline_date:is_before(self.date, 'day') and not self.headline:is_done() then
      return true
    end
    return false
  end

  if self.headline_date:get_adjusted_date():is_same_or_before(self.date, 'day') and not self.headline:is_done() then
    return true
  end

  return false
end

function AgendaItem:_is_valid_for_date()
  if not self.headline_date.active or self.headline_date:is_closed() or self.headline_date:is_obsolete_range_end() then
    return false
  end

  if self.headline:is_done() then
    if self.headline_date:is_deadline() and config.org_agenda_skip_deadline_if_done then
      return false
    end
    if self.headline_date:is_scheduled() and config.org_agenda_skip_scheduled_if_done then
      return false
    end
  end

  if
    (self.headline_date:is_deadline() or self.headline_date:is_scheduled()) and self.headline_date.is_date_range_end
  then
    return false
  end

  if not self.headline_date:is_scheduled() or not self.headline_date:get_negative_adjustment() then
    return self.is_same_day or self.is_in_date_range
  end

  return false
end

---@private
---@return string
function AgendaItem:_time_label()
  local time = self:_format_time(self.headline_date)
  return self.compact and time .. ' ' or add_padding(time)
end

---@private
---@return string
function AgendaItem:_generate_single_label()
  local time = self.headline_date:has_time() and self:_time_label() or ''
  if self.headline_date:is_deadline() then
    if self.compact then
      return self.is_same_day and 'Due' or self:_deadline_status()
    end
    if self.is_same_day then
      return time .. 'Deadline:'
    end
    return self.headline_date:humanize(self.date) .. ':'
  end

  if self.headline_date:is_scheduled() then
    if self.is_same_day then
      return time ~= '' and vim.trim(time) or (self.compact and 'Plan' or 'Scheduled:')
    end

    return ('Plan %+dd'):format(self.headline_date:diff(self.date))
  end

  if self.headline_date.is_date_range_start then
    if not self.is_in_date_range then
      return time
    end
    local range = string.format('(%d/%d):', self.date:diff(self.headline_date) + 1, self.date_range_days)
    if not self.is_same_day then
      return range
    end
    return time .. range
  end

  if self.headline_date.is_date_range_end then
    local range = string.format('(%d/%d):', self.date_range_days, self.date_range_days)
    return time .. range
  end

  return time
end

---@param companion OrgAgendaItem
function AgendaItem:set_companion(companion)
  self.companion = companion
  self:_generate_data()
end

---@private
---@return string
function AgendaItem:_deadline_status()
  local days = self.real_date:diff(self.date)
  if days > 0 then
    return ('Due in %dd'):format(days)
  elseif days < 0 then
    return ('Overdue %dd'):format(-days)
  end
  return self.is_today and 'Due today' or 'Due'
end

---@private
---@return string label
---@return OrgAgendaLineTokenOpts? deadline_note
function AgendaItem:_generate_label()
  if not self.companion then
    if self.compact and self.is_same_day and self.headline_date:is_deadline() and self.real_date:has_time() then
      return vim.trim(self:_time_label()), { content = '[Due]', hl_group = self:get_hlgroup() }
    end
    return self:_generate_single_label()
  end
  -- The primary item determines sorting, regardless of which date supplies the label.
  local scheduled, deadline = self, self.companion
  if self.headline_date:is_deadline() then
    scheduled, deadline = self.companion, self
  end
  if not scheduled.headline_date:is_scheduled() or not deadline.headline_date:is_deadline() then
    local primary = self:_generate_single_label():gsub(':$', '')
    return primary .. ', ' .. self.companion:_generate_single_label()
  end

  local label = scheduled:_generate_single_label()
  local status = deadline:_deadline_status()
  if deadline.is_same_day and deadline.real_date:has_time() then
    -- A timed deadline occupies the time column, so move the plan into the note.
    local offset = scheduled.is_same_day and '' or (' %+dd'):format(scheduled.headline_date:diff(self.date))
    status = status .. ' · ' .. markers.source.Plan .. offset
    label = vim.trim(deadline:_time_label())
  end
  return label, { content = '[' .. status .. ']', hl_group = deadline:get_hlgroup() }
end

---@private
---@param date OrgDate
function AgendaItem:_format_time(date)
  local formatted_time = date:format_time()

  -- e.g. <2024-09-24 Sun 10:00-11:00>
  if date:has_time_range() then
    return formatted_time
  end

  local date_range_end = date:get_date_range_end()

  -- Format same day date ranges as a time range if the date itself
  -- does not have a time range (e.g. <2023-09-24 Sun 10:00-11:00)
  -- example: <2023-09-24 Sun 10:00>--<2023-09-24 Sun 11:00>
  -- result: 10:00-11:00
  if date_range_end and date_range_end:is_same(date, 'day') and date_range_end:has_time() then
    return formatted_time .. '-' .. date_range_end:format_time()
  end

  return formatted_time
end

---@return string | nil
function AgendaItem:get_hlgroup()
  if self.headline_date:is_deadline() then
    if self.headline:is_done() then
      return hl_map.ok
    end
    if self.is_today and self.headline_date:is_after(self.date, 'day') then
      local diff = math.abs(self.date:diff(self.headline_date))
      if diff <= FUTURE_DEADLINE_AS_WARNING_DAYS then
        return hl_map.upcoming_deadline
      end
      return nil
    end

    return hl_map.deadline
  end

  if self.headline_date:is_scheduled() then
    if self.headline_date:is_past('day') and not self.headline:is_done() then
      return hl_map.warning
    end

    return hl_map.ok
  end

  return nil
end

---@return string
function AgendaItem:get_label_hlgroup()
  -- A merged deadline has its own highlight after the title.
  if self.is_same_day and self.real_date:has_time() and (self.deadline_note or self.headline_date:is_scheduled()) then
    return '@org.agenda.time'
  end
  local item = self
  if self.deadline_note and self.headline_date:is_deadline() and self.companion then
    item = self.companion
  end
  return item:get_hlgroup() or '@org.agenda.time'
end

function AgendaItem:get_todo_hlgroup()
  local todo_keyword, _, type = self.headline:get_todo()
  if not todo_keyword then
    return
  end
  return hl_map[todo_keyword] or hl_map[type], todo_keyword
end

function AgendaItem:get_priority_hlgroup()
  local priority = self.headline:get_priority()
  if not priority or priority == '' then
    return
  end
  local face = hl_map.priority[priority]
  return face and face.hl_group, priority
end

-- Read each field once for both column measurement and rendering.
function AgendaItem:prepare_task_columns()
  local todo_hl, todo = self:get_todo_hlgroup()
  local priority_hl, priority = self:get_priority_hlgroup()
  self.todo_initial = todo and markers.initial(todo) or ''
  self.priority_label = priority and ('[#%s]'):format(priority) or ''
  self.todo_hl_group = todo_hl
  self.priority_hl_group = priority_hl
end

return AgendaItem
