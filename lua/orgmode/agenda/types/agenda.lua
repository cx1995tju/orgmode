local Date = require('orgmode.objects.date')
local Files = require('orgmode.files')
local names = require('orgmode.files.display_name')
local config = require('orgmode.config')
local AgendaFilter = require('orgmode.agenda.filter')
local AgendaItem = require('orgmode.agenda.agenda_item')
local markers = require('orgmode.agenda.markers')
local Actual = require('orgmode.agenda.actual')
local AgendaView = require('orgmode.agenda.view.init')
local AgendaLine = require('orgmode.agenda.view.line')
local AgendaLineToken = require('orgmode.agenda.view.token')
local ClockReport = require('orgmode.clock.report')
local utils = require('orgmode.utils')
local SortingStrategy = require('orgmode.agenda.sorting_strategy')
local Promise = require('orgmode.utils.promise')

---@class OrgAgendaDay
---@field day OrgDate
---@field date_text? string
---@field agenda_items OrgAgendaItem[]
---@field category_length number
---@field label_length number
---@field todo_length number
---@field priority_length number
---@field category? string Shared category displayed in the date heading

---@class OrgAgendaTypeOpts
---@field files OrgFiles
---@field highlighter OrgHighlighter
---@field agenda_filter OrgAgendaFilter
---@field filter? string
---@field tag_filter? string
---@field category_filter? string
---@field agenda_files string | string[] | nil
---@field span? OrgAgendaSpan
---@field from? OrgDate
---@field start_on_weekday? number
---@field start_day? string
---@field header? string
---@field show_clock_report? boolean
---@field sorting_strategy? OrgAgendaSortingStrategy[]
---@field remove_tags? boolean
---@field id? string

---@class OrgAgendaType:OrgAgendaViewType
---@field files OrgFiles
---@field highlighter OrgHighlighter
---@field agenda_filter OrgAgendaFilter
---@field filter? OrgAgendaFilter
---@field tag_filter? OrgAgendaFilter
---@field category_filter? OrgAgendaFilter
---@field agenda_files string | string[] | nil
---@field span? OrgAgendaSpan
---@field from? OrgDate
---@field to? OrgDate
---@field bufnr? number
---@field start_on_weekday? number
---@field start_day? string
---@field header? string
---@field show_clock_report? boolean
---@field hide_deadline_warnings boolean
---@field calendar_mode 'Plan'|'Actual'|'Both'
---@field source_width number
---@field repeat_mode 'Smart'|'All'|'First'
---@field clock_report? OrgClockReport
---@field clock_report_view? OrgAgendaView
---@field sorting_strategy? OrgAgendaSortingStrategy[]
---@field remove_tags? boolean
---@field valid_filters? OrgAgendaFilter[]
---@field id? string
---@field private _grid_times { hour: number, min: number }[]
local OrgAgendaType = {}
OrgAgendaType.__index = OrgAgendaType

local function is_overview(span)
  return span == 'week' or span == 'month' or span == 'year'
end

local function overview_category(category, date)
  -- Keep the source date when a daily note is closed on another day.
  local parent, stamp = category:match('^(.+)/(%d%d%d%d%-%d%d%-%d%d)$')
  if stamp then
    if stamp == date:format('%Y-%m-%d') then
      category = parent
    elseif tonumber(stamp:sub(1, 4)) == date.year then
      category = parent .. '/' .. stamp:sub(6)
    end
  end
  -- Bound the shared column without losing either end of a long path.
  local limit = 16
  if vim.api.nvim_strwidth(category) <= limit then
    return category
  end
  local chars = vim.fn.split(category, [[\zs]])
  local left, right = '', ''
  for _, char in ipairs(chars) do
    if vim.api.nvim_strwidth(left .. char) > 6 then
      break
    end
    left = left .. char
  end
  local remaining = limit - vim.api.nvim_strwidth(left .. '…')
  for i = #chars, 1, -1 do
    if vim.api.nvim_strwidth(chars[i] .. right) > remaining then
      break
    end
    right = chars[i] .. right
  end
  return left .. '…' .. right
end

---@param opts OrgAgendaTypeOpts
function OrgAgendaType:new(opts)
  local data = {
    files = opts.files,
    highlighter = opts.highlighter,
    agenda_filter = opts.agenda_filter,
    filter = opts.filter and AgendaFilter:new():parse(opts.filter, true) or nil,
    tag_filter = opts.tag_filter and AgendaFilter:new({ types = { 'tags' } }):parse(opts.tag_filter, true) or nil,
    category_filter = opts.category_filter and AgendaFilter:new({ types = { 'categories' } })
      :parse(opts.category_filter, true) or nil,
    span = opts.span or config:get_agenda_span(),
    from = opts.from or Date.today(),
    to = nil,
    clock_report = nil,
    show_clock_report = opts.show_clock_report or false,
    hide_deadline_warnings = false,
    calendar_mode = 'Plan',
    repeat_mode = 'Smart',
    start_on_weekday = utils.if_nil(opts.start_on_weekday, config.org_agenda_start_on_weekday),
    start_day = utils.if_nil(opts.start_day, config.org_agenda_start_day),
    agenda_files = opts.agenda_files,
    header = opts.header,
    sorting_strategy = opts.sorting_strategy or vim.tbl_get(config.org_agenda_sorting_strategy, 'agenda') or {},
    id = opts.id,
    remove_tags = utils.if_nil(opts.remove_tags, config.org_agenda_remove_tags),
  }
  data.valid_filters = vim.tbl_filter(function(filter)
    return filter and true or false
  end, {
    data.filter,
    data.tag_filter,
    data.category_filter,
    data.agenda_filter,
  })
  local this = setmetatable(data, OrgAgendaType)
  this:_set_date_range()
  this:_setup_agenda_files()
  return this
end

function OrgAgendaType:prepare()
  return Promise.resolve(self)
end

function OrgAgendaType:redo()
  if self.agenda_files then
    self.files:load_sync(true)
  end
end

function OrgAgendaType:_setup_agenda_files()
  if not self.agenda_files then
    return
  end
  self.files = Files:new({
    paths = self.agenda_files,
    cache = true,
  }):load_sync(true)
end

function OrgAgendaType:advance_span(count, direction)
  count = count or 1
  direction = direction * count
  local action = { [self.span] = direction }
  if type(self.span) == 'number' then
    action = { day = self.span * direction }
  end
  self.from = self.from:add(action)
  self.to = self.to:add(action)
  return self
end

function OrgAgendaType:change_span(span)
  if span == self.span then
    return
  end
  if span == 'year' then
    local c = vim.fn.confirm('Are you sure you want to print agenda for the whole year?', '&Yes\n&No')
    if c ~= 1 then
      return
    end
  end
  local from = nil
  if self.view and self.view:is_in_range() then
    local agenda_line = self:get_line(vim.fn.line('.'))
    local metadata = agenda_line and agenda_line.metadata or {}
    ---@type OrgDate
    local cursor_date = metadata.agenda_day or metadata.date or (metadata.agenda_item and metadata.agenda_item.date)
    if cursor_date and type(span) == 'string' then
      from = cursor_date:start_of(span)
    end
  end
  self.span = span
  self:_set_date_range(from)
  return self
end

function OrgAgendaType:_jump_to_date(date)
  for _, line in ipairs(self.view.lines) do
    if line.metadata.agenda_day and line.metadata.agenda_day:is_same(date, 'day') then
      return vim.fn.cursor({ line.line_nr, 0 })
    end
  end
end

function OrgAgendaType:goto_date(date)
  self.to = nil
  self:_set_date_range(date)
  local was_line_in_view = self.view:is_in_range(vim.fn.line('.'))
  self.after_render = function()
    if was_line_in_view then
      self:_jump_to_date(date)
    end
  end
end

function OrgAgendaType:reset()
  return self:goto_date(Date.today())
end

---@return OrgAgendaLine[]
function OrgAgendaType:get_lines()
  return self.view.lines
end

---@param row number
---@return OrgAgendaLine | nil
function OrgAgendaType:get_line(row)
  return utils.find(self.view.lines, function(line)
    return line.line_nr == row
  end)
end

---@private
---@param line? number
---@return OrgDate
function OrgAgendaType:_get_jump_to_date(line)
  line = line or vim.fn.line('.')
  if not self.view then
    return Date.now():start_of('day')
  end
  if self.span == 'day' then
    return self.from
  end

  local agenda_line = self:get_line(line)
  if not agenda_line then
    return self.from
  end

  ---@type OrgDate
  local agenda_line_date = agenda_line.metadata.agenda_day
    or agenda_line.metadata.date
    or (agenda_line.metadata.agenda_item and agenda_line.metadata.agenda_item.date)

  if not agenda_line_date then
    return self.from
  end

  -- A rolling month or year can include dates from the next month or year.
  if agenda_line_date >= self.from and agenda_line_date < self.to then
    return agenda_line_date
  end

  if self.span == 'week' then
    local range = self.from:get_range_until(self.to)
    for _, date in ipairs(range) do
      if date:get_isoweekday() == agenda_line_date:get_isoweekday() then
        return date
      end
    end
  end

  if self.span == 'month' then
    return self.from:set({ day = agenda_line_date.day })
  end

  if self.span == 'year' then
    return self.from:set({ day = agenda_line_date.day, month = agenda_line_date.month })
  end

  return self.from
end

local function day_highlight(day)
  if day:is_today() then
    return day:is_weekend() and '@org.agenda.weekend.today' or '@org.agenda.today'
  end
  return day:is_weekend() and '@org.agenda.weekend' or '@org.agenda.day'
end

-- Keep dates, times and categories in the same columns throughout the overview.
local function overview_columns(days)
  local columns = { date = 0, label = 0, category = 0, todo = 0, priority = 0 }
  for _, day in ipairs(days) do
    local marker = day.day:is_today() and '> ' or '  '
    day.date_text = marker .. day.day:format('%m-%d %a')
    columns.date = math.max(columns.date, vim.api.nvim_strwidth(day.date_text))
    columns.label = math.max(columns.label, day.label_length)
    columns.category = math.max(columns.category, day.category_length)
    columns.todo = math.max(columns.todo, day.todo_length)
    columns.priority = math.max(columns.priority, day.priority_length)
  end
  return columns
end

---@private
---@param view OrgAgendaView
---@param days OrgAgendaDay[]
function OrgAgendaType:_render_overview(view, days)
  local columns = overview_columns(days)
  local by_month = self.span ~= 'week'
  local month_start
  for _, day in ipairs(days) do
    local date = day.day
    if #day.agenda_items == 0 then
      if not by_month then
        view:add_line(AgendaLine:single_token({
          content = day.date_text,
          hl_group = day_highlight(date),
        }, { metadata = { agenda_day = date, depth = 0 } }))
      end
    else
      if by_month and (not month_start or month_start.month ~= date.month or month_start.year ~= date.year) then
        month_start = date
        view:add_line(AgendaLine:single_token({
          content = date:format('%B %Y'),
          hl_group = '@org.bold',
        }, { metadata = { depth = 0, date = date } }))
      end
      local previous_category
      for i, item in ipairs(day.agenda_items) do
        local first = i == 1
        local metadata = {
          depth = (by_month and 1 or 0) + (first and 0 or 1),
          agenda_day = first and date or nil,
          date_column = {
            content = utils.pad_right(first and day.date_text or '', columns.date + 1),
            hl_group = first and day_highlight(date) or nil,
            trim_for_hl = true,
          },
          label_length = columns.label,
          category_length = columns.category,
          todo_length = columns.todo,
          priority_length = columns.priority,
        }
        if item.index then
          local category = item.source_name
          metadata.hide_category = category == previous_category
          previous_category = category
          view:add_line(self:_build_line(item, metadata))
        else
          previous_category = nil
          view:add_line(self:_build_time_grid_line(item, metadata))
        end
      end
    end
  end
end

---@private
---@param view OrgAgendaView
---@param days OrgAgendaDay[]
function OrgAgendaType:_render_days(view, days)
  for _, day in ipairs(days) do
    local day_line = AgendaLine:single_token({
      content = day.day:format('%A %d %B %Y'),
      hl_group = day_highlight(day.day),
    }, { metadata = { agenda_day = day.day, depth = 0 } })
    if day.category then
      day_line:add_token(AgendaLineToken:new({
        content = ' ·  ' .. day.category,
        hl_group = '@org.agenda.calendar.category',
      }))
    end
    view:add_line(day_line)
    for _, item in ipairs(day.agenda_items) do
      if item.index then
        view:add_line(self:_build_line(item, day))
      else
        view:add_line(self:_build_time_grid_line(item))
      end
    end
  end
end

---@param bufnr? number
---@param current_line? number
function OrgAgendaType:render(bufnr, current_line)
  self.bufnr = bufnr or 0
  local jump_to_date = self.from
  local was_line_in_view = true
  if self.view then
    was_line_in_view = self.view:is_in_range(current_line)
  end
  if was_line_in_view then
    jump_to_date = self:_get_jump_to_date(current_line)
  end
  self.source_width = markers.width()
  local agenda_days = self:_get_agenda_days()

  local agendaView = AgendaView:new({ bufnr = self.bufnr, highlighter = self.highlighter })
  local title = self:_get_title() .. ' [' .. self.calendar_mode .. ']'
  if self.calendar_mode ~= 'Actual' then
    title = title .. ' [Repeats: ' .. self.repeat_mode .. ']'
      .. (self.hide_deadline_warnings and ' [Deadline warnings hidden]' or '')
  end
  agendaView:add_line(AgendaLine:single_token({
    content = title,
    hl_group = '@org.agenda.header',
  }))

  if is_overview(self.span) then
    self:_render_overview(agendaView, agenda_days)
  else
    self:_render_days(agendaView, agenda_days)
  end

  if self.show_clock_report then
    agendaView:add_line(AgendaLine:single_token({
      content = '',
    }))
    local clock_report = ClockReport:new({
      from = self.from,
      to = self.to,
      files = self.files,
    }):get_table_report(agendaView.lines[#agendaView.lines].line_nr)

    for _, row in ipairs(clock_report.rows) do
      local line = AgendaLine:new({
        separator = '|',
      })
      for i, cell in ipairs(row.cells) do
        if i == 1 then
          line:add_token(AgendaLineToken:new({
            content = '',
            hl_group = '@org.bold',
          }))
        end
        local hl_group = '@org.bold'
        if cell.reference then
          line.headline = cell.reference
          hl_group = '@org.hyperlink'
        end
        line:add_token(AgendaLineToken:new({
          content = cell.content,
          hl_group = hl_group,
          trim_for_hl = true,
        }))
      end
      line:add_token(AgendaLineToken:new({
        content = '',
        hl_group = '@org.bold',
      }))
      agendaView:add_line(line)
    end
  end

  self.view = agendaView:render()
  if self.after_render then
    self.after_render()
    self.after_render = nil
  elseif was_line_in_view then
    self:_jump_to_date(jump_to_date)
  end
  return self.view
end

---@param grid_line { real_date: OrgDate, is_same_day: boolean, is_now: boolean, is_placeholder?: boolean, hl_group?: string }
---@param metadata? table
---@return OrgAgendaLine
function OrgAgendaType:_build_time_grid_line(grid_line, metadata)
  metadata = metadata or { depth = 1 }
  metadata.date = grid_line.real_date
  local line = AgendaLine:new({ metadata = metadata })
  local grid_hl = grid_line.hl_group or '@org.agenda.time_grid'

  if metadata.date_column then
    line:add_token(AgendaLineToken:new(metadata.date_column))
  end
  line:add_token(AgendaLineToken:new({ content = (' '):rep(self.source_width) }))
  local indent = metadata.date_column and '' or '  '
  local time = indent .. grid_line.real_date:format_time() .. ' ' .. config.org_agenda_time_grid.time_separator
  line:add_token(AgendaLineToken:new({
    content = grid_line.is_placeholder and (' '):rep(vim.api.nvim_strwidth(time)) or time,
    hl_group = grid_hl,
  }))
  line:add_token(AgendaLineToken:new({
    content = grid_line.is_now and config.org_agenda_current_time_string or config.org_agenda_time_grid.time_label,
    hl_group = grid_hl,
  }))

  return line
end

---@param date_range OrgDate[]
---@param agenda_day OrgAgendaDay
---@return { real_date: OrgDate, is_same_day: boolean, is_now: boolean }[]
function OrgAgendaType:_prepare_grid_lines(date_range, agenda_day)
  if not config.org_agenda_use_time_grid then
    return {}
  end

  local time_grid_opts = config.org_agenda_time_grid
  if not time_grid_opts or not time_grid_opts.type or #time_grid_opts.type == 0 then
    return {}
  end

  local today = false
  local weekly = false
  local daily = false
  local require_timed = false
  local remove_match = false
  local remove_range_match = false

  for _, t in ipairs(time_grid_opts.type) do
    if t == 'daily' then
      daily = true
    end
    if t == 'weekly' then
      weekly = true
    end
    if t == 'today' then
      today = true
    end
    if t == 'require-timed' then
      require_timed = true
    end
    if t == 'remove-match' then
      remove_match = true
    end
    if t == 'remove-range-match' then
      remove_range_match = true
    end
  end

  local show_grid = (daily and #date_range == 1) or weekly
  if not show_grid and today then
    show_grid = agenda_day.day:is_today()
  end

  local same_day_agenda_items_with_time = {}
  local agenda_items_with_range_time = {}

  if require_timed or remove_match or remove_range_match then
    for _, agenda_item in ipairs(agenda_day.agenda_items) do
      if agenda_item.is_same_day and agenda_item.real_date:has_time() then
        table.insert(same_day_agenda_items_with_time, agenda_item)
        if remove_range_match and agenda_item.real_date:has_time_range() then
          table.insert(agenda_items_with_range_time, {
            from = agenda_item.real_date,
            hl_group = agenda_item:get_hlgroup(),
            to = Date.from_timestamp(agenda_item.real_date.timestamp_end),
          })
        end
      end
    end
  end

  if show_grid and require_timed then
    show_grid = #same_day_agenda_items_with_time > 0
  end

  if not show_grid then
    return {}
  end

  local grid_lines = {}
  local now = Date.now()
  for _, time in ipairs(self:_parse_grid_times()) do
    local date = agenda_day.day:set({
      hour = time.hour,
      min = time.min,
      date_only = false,
    })
    if remove_match then
      for _, item in ipairs(same_day_agenda_items_with_time) do
        if item.real_date:is_same(date) then
          goto continue
        end
      end
    end
    if remove_range_match then
      for _, range in ipairs(agenda_items_with_range_time) do
        if date >= range.from and date < range.to then
          table.insert(grid_lines, {
            real_date = date,
            is_same_day = true,
            is_now = false,
            is_placeholder = true,
            hl_group = range.hl_group,
          })
          goto continue
        end
      end
    end
    if date:is_today() and date > now and (#grid_lines == 0 or grid_lines[#grid_lines].real_date < now) then
      local now_line = {
        real_date = now,
        is_same_day = true,
        is_now = true,
      }
      table.insert(grid_lines, now_line)
    end
    table.insert(grid_lines, {
      real_date = date,
      is_same_day = true,
      is_now = false,
    })

    ::continue::
  end
  return grid_lines
end

function OrgAgendaType:_parse_grid_times()
  if self._grid_times then
    return self._grid_times
  end
  local grid_times = {}
  for _, time in ipairs(config.org_agenda_time_grid.times) do
    local str = tostring(time)
    table.insert(grid_times, {
      min = tonumber(str:sub(#str - 1, #str)),
      hour = tonumber(str:sub(1, #str - 2)),
    })
  end
  self._grid_times = grid_times
  return grid_times
end

---@private
---@param agenda_item OrgAgendaItem
---@param metadata table<string, any>
---@return OrgAgendaLine
function OrgAgendaType:_build_line(agenda_item, metadata)
  local headline = agenda_item.headline
  local line = AgendaLine:new({
    line_hl_group = headline:is_clocked_in() and 'Visual' or nil,
    headline = headline,
    metadata = {
      agenda_item = agenda_item,
      depth = metadata.depth or 1,
      agenda_day = metadata.agenda_day,
      date_column = metadata.date_column,
      hide_category = metadata.hide_category,
      category_length = metadata.category_length,
      label_length = metadata.label_length,
      todo_length = metadata.todo_length,
      priority_length = metadata.priority_length,
    },
  })
  line:add_token(AgendaLineToken:new(metadata.date_column or { content = ' ' }))
  local kind, label = agenda_item:calendar_columns()
  local mark = markers.source[kind]
  local group = markers.highlights[kind] or agenda_item:get_label_hlgroup()
  line:add_token(AgendaLineToken:new({
    content = utils.pad_right(mark, self.source_width),
    hl_group = mark ~= '' and group or nil,
    trim_for_hl = true,
  }))
  if metadata.label_length > 0 then
    line:add_token(AgendaLineToken:new({
      content = utils.pad_right(label, metadata.label_length + 1),
      hl_group = label ~= '' and agenda_item:get_label_hlgroup() or nil,
      trim_for_hl = true,
    }))
  end
  if metadata.category_length > 0 then
    local category = metadata.hide_category and '' or agenda_item.category_label
    line:add_token(AgendaLineToken:new({
      content = utils.pad_right(category, metadata.category_length + 1),
      hl_group = category ~= '' and '@org.agenda.calendar.category' or nil,
      trim_for_hl = true,
    }))
  end
  if metadata.todo_length > 0 then
    line:add_token(AgendaLineToken:new({
      content = utils.pad_right(agenda_item.todo_initial, metadata.todo_length),
      hl_group = agenda_item.todo_hl_group,
      trim_for_hl = true,
    }))
  end
  if not agenda_item.compact and metadata.priority_length > 0 then
    line:add_token(AgendaLineToken:new({
      content = utils.pad_right(agenda_item.priority_label, metadata.priority_length),
      hl_group = agenda_item.priority_hl_group,
      trim_for_hl = true,
    }))
  end
  line:add_token(AgendaLineToken:new({
    content = headline:get_title(),
    add_markup_to_headline = rawget(headline, '_data') == nil and headline or nil,
  }))
  if agenda_item.compact and agenda_item.priority_label ~= '' then
    line:add_token(AgendaLineToken:new({
      content = agenda_item.priority_label,
      hl_group = agenda_item.priority_hl_group,
    }))
  end
  if agenda_item.deadline_note and (kind ~= 'Due' or agenda_item.companion) then
    line:add_token(AgendaLineToken:new(agenda_item.deadline_note))
  end
  if not self.remove_tags then
    line:add_tags()
  end

  return line
end

local function measure_task_columns(columns, item)
  columns.todo_length = math.max(columns.todo_length, vim.api.nvim_strwidth(item.todo_initial))
  if not item.compact then
    columns.priority_length = math.max(columns.priority_length, vim.api.nvim_strwidth(item.priority_label))
  end
end

---@param agenda_line OrgAgendaLine
---@param headline OrgHeadline
function OrgAgendaType:rerender_agenda_line(agenda_line, headline)
  -- An edit to the headline applies to every time slot in this view.
  local widths = {}
  local shared_scope = is_overview(self.span) and 'overview'
  for _, row in ipairs(self:get_lines()) do
    local item = row.metadata.agenda_item
    if item then
      if row.headline == agenda_line.headline then
        item:set_headline(headline)
        item:prepare_task_columns()
      end
      local key = shared_scope or item.date
      widths[key] = widths[key] or { todo_length = 0, priority_length = 0 }
      measure_task_columns(widths[key], item)
    end
  end
  -- Adding the first state or removing the last one also shifts sibling titles.
  for _, row in ipairs(self:get_lines()) do
    local metadata = row.metadata
    local item = metadata.agenda_item
    if item then
      local columns = widths[shared_scope or item.date]
      local resized = columns.todo_length ~= metadata.todo_length or columns.priority_length ~= metadata.priority_length
      if resized or row.headline == agenda_line.headline then
        metadata.todo_length = columns.todo_length
        metadata.priority_length = columns.priority_length
        self.view:replace_line(row, self:_build_line(item, metadata))
      end
    end
  end
end

-- Only pair planning labels. Each ordinary timestamp is its own calendar entry.
---@param items OrgAgendaItem[]
---@param planning_rows table<OrgHeadline, number>
---@param item OrgAgendaItem
local function add_item(items, planning_rows, item)
  if not item.headline_date:is_planning_date() then
    table.insert(items, item)
    return
  end

  local row = planning_rows[item.headline]
  local previous = items[row]
  if not previous then
    table.insert(items, item)
    planning_rows[item.headline] = #items
    return
  end

  -- Keep a timed appointment in its chronological position, even when paired
  -- with a deadline reminder. Two timed appointments need separate rows.
  local timed = item.is_same_day and item.real_date:has_time()
  local previous_timed = previous.is_same_day and previous.real_date:has_time()
  if timed and previous_timed then
    table.insert(items, item)
  elseif timed or (not previous_timed and item.headline_date:is_deadline()) then
    item:set_companion(previous)
    items[row] = item
  else
    previous:set_companion(item)
  end
end

---@param day OrgAgendaDay
local function measure_columns(day, compact)
  day.todo_length, day.priority_length = 0, 0
  for i, item in ipairs(day.agenda_items) do
    local category = names.entry(item.headline)
    item.source_name = category
    if i == 1 then
      day.category = category
    elseif day.category ~= category then
      day.category = nil
    end
    item.category_label = compact and overview_category(category, day.day) or category
    day.category_length = math.max(day.category_length, vim.api.nvim_strwidth(item.category_label))
    local _, label = item:calendar_columns()
    day.label_length = math.max(day.label_length, vim.api.nvim_strwidth(label))
    item:prepare_task_columns()
    measure_task_columns(day, item)
  end
  if day.category and not compact then
    day.category_length = 0
  end
end

-- Compute the visible periods once per render, including for numeric spans.
local function repeat_windows(days, start_on_weekday)
  local windows = {}
  local today = Date.today()
  if days > 1 then
    windows['1d'] = { from = today.timestamp, to = today:add({ day = 1 }).timestamp }
  end
  if days > 7 then
    local start = today:subtract({ day = (today:get_isoweekday() - (start_on_weekday or 1)) % 7 })
    windows['1w'] = { from = start.timestamp, to = start:add({ week = 1 }).timestamp }
    windows['7d'] = windows['1w']
  end
  if days > 31 then
    local start = today:start_of('month')
    windows['1m'] = { from = start.timestamp, to = start:add({ month = 1 }).timestamp }
  end
  return windows
end

---@return OrgAgendaDay[]
function OrgAgendaType:_get_agenda_days()
  local dates = self.from:get_range_until(self.to)
  local compact = is_overview(self.span)
  local agenda_days = {}

  local headline_dates = {}
  local actual = self.calendar_mode ~= 'Plan' and Actual:new(self.from, self.to) or nil
  local windows = self.repeat_mode == 'Smart' and repeat_windows(#dates, self.start_on_weekday) or {}
  local repeat_count = self.repeat_mode == 'All' and math.huge or nil
  local function collect(headline)
    if actual then
      actual:collect(headline)
      if self.calendar_mode == 'Actual' then
        return
      end
    end
    for _, date in ipairs(headline:get_valid_dates_for_agenda()) do
      local repeater = date:get_repeater()
      -- +, ++ and .+ differ on completion, not in the calendar.
      local interval = repeater and repeater:match('%d+%a')
      table.insert(headline_dates, {
        headline_date = date,
        headline = headline,
        window = windows[interval],
        first_only = repeater and self.repeat_mode == 'First',
      })
    end
  end

  local index = self.files.index
  if index and index.data then
    for _, headline in ipairs(index:get_all_headlines()) do
      if not headline:is_archived() then
        collect(headline)
      end
    end
  else
    for _, orgfile in ipairs(self.files:all()) do
      for _, headline in ipairs(orgfile:get_opened_headlines()) do
        collect(headline)
      end
    end
  end

  for _, day in ipairs(dates) do
    local date = { day = day, agenda_items = {}, category_length = 0, label_length = 0 }

    local planning_rows = {}
    local hide_warnings = self.hide_deadline_warnings and day:is_today()
    for index, item in ipairs(headline_dates) do
      -- Check before creating reminders so First cannot carry a repeating plan onto today.
      if item.first_only and not item.headline_date:is_same_day(day) then
        goto continue
      end
      if item.window and (day.timestamp < item.window.from or day.timestamp >= item.window.to) then
        goto continue
      end
      -- Skip the advance reminder before merging it with today's scheduled item.
      if hide_warnings and item.headline_date:is_deadline() and item.headline_date:is_after(day, 'day') then
        goto continue
      end
      local headline = item.headline
      local agenda_item = AgendaItem:new(item.headline_date, headline, day, index, repeat_count, compact)
      if agenda_item.is_valid and self:_matches_filters(headline) then
        add_item(date.agenda_items, planning_rows, agenda_item)
      end
      ::continue::
    end

    if actual then
      for i, record in ipairs(actual:for_day(day)) do
        if self:_matches_filters(record.headline) then
          local item = AgendaItem:new(record.date, record.headline, day, #headline_dates + i, nil, compact)
          item.actual = record
          table.insert(date.agenda_items, item)
        end
      end
    end
    measure_columns(date, compact)
    vim.list_extend(date.agenda_items, self:_prepare_grid_lines(dates, date))
    date.agenda_items = self:_sort(date.agenda_items)

    table.insert(agenda_days, date)
  end

  return agenda_days
end

function OrgAgendaType:toggle_deadline_warnings()
  self.hide_deadline_warnings = not self.hide_deadline_warnings
end

local next_repeat_mode = { Smart = 'All', All = 'First', First = 'Smart' }

function OrgAgendaType:cycle_repeats()
  self.repeat_mode = next_repeat_mode[self.repeat_mode]
end

local next_calendar_mode = { Plan = 'Actual', Actual = 'Both', Both = 'Plan' }

function OrgAgendaType:cycle_calendar_mode()
  self.calendar_mode = next_calendar_mode[self.calendar_mode]
end

function OrgAgendaType:toggle_clock_report()
  self.show_clock_report = not self.show_clock_report
  return self
end

function OrgAgendaType:_matches_filters(headline)
  for _, filter in ipairs(self.valid_filters) do
    if filter and not filter:matches(headline) then
      return false
    end
  end
  return true
end

function OrgAgendaType:_set_date_range(from)
  local span = self.span
  from = from or self.from

  if self.start_on_weekday then
    local is_week = span == 'week' or span == '7'
    if is_week and from:is_same(Date.today(), 'week') then
      from = from:set_isoweekday(self.start_on_weekday)
    end
  end
  local to = nil
  local modifier = { [span] = 1 }
  if type(span) == 'number' then
    modifier = { day = span }
  end

  to = from:add(modifier)

  if self.start_day and type(self.start_day) == 'string' then
    from = from:adjust(self.start_day)
    to = to:adjust(self.start_day)
  end

  self.span = span
  self.from = from
  self.to = to
end

---@return string
function OrgAgendaType:_get_title()
  if self.header ~= nil then
    return self.header
  end
  local span = self.span
  if is_overview(span) then
    local last = self.to:subtract({ day = 1 })
    return utils.capitalize(span) .. '  ' .. self.from:format('%Y-%m-%d') .. ' – ' .. last:format('%Y-%m-%d')
  end
  if type(span) == 'number' then
    span = string.format('%d days', span)
  end
  local span_number = ''
  span_number = string.format(' (W%s)', self.from:format('%V'))
  return utils.capitalize(span) .. '-agenda' .. span_number .. ':'
end

---@private
---@param agenda_items OrgAgendaItem[]
---@return OrgAgendaItem[]
function OrgAgendaType:_sort(agenda_items)
  ---@param agenda_item OrgAgendaItem
  local make_entry = function(agenda_item)
    return {
      date = agenda_item.real_date,
      headline = agenda_item.headline,
      index = agenda_item.index,
      is_day_match = agenda_item.is_same_day,
    }
  end

  return SortingStrategy.sort(agenda_items, self.sorting_strategy, make_entry)
end

return OrgAgendaType
