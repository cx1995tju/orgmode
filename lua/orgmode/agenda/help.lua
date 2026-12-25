local layout = require('orgmode.objects.help_layout')
local config = require('orgmode.config')
local markers = require('orgmode.agenda.markers')
local M = {}

local left = {
  {
    'Calendar only',
    'org_agenda_cycle_calendar_mode', 'org_agenda_cycle_repeats', 'org_agenda_toggle_deadline_warnings',
    'org_agenda_day_view', 'org_agenda_week_view', 'org_agenda_month_view', 'org_agenda_year_view',
    'org_agenda_goto_today', 'org_agenda_goto_date', 'org_agenda_earlier', 'org_agenda_later',
    'org_agenda_clockreport_mode',
  },
  {
    'Filter and navigate',
    'org_agenda_filter', 'org_agenda_cycle_grouping', 'org_agenda_toggle_tags', 'org_agenda_switch_to', 'org_agenda_goto',
    'org_agenda_preview', 'org_agenda_open_at_point', 'org_agenda_redo', 'org_agenda_show_help', 'org_agenda_quit',
  },
}

local right = {
  {
    'Tasks',
    'org_agenda_todo', 'org_agenda_schedule', 'org_agenda_deadline', 'org_agenda_priority',
    'org_agenda_priority_up', 'org_agenda_priority_down', 'org_agenda_set_tags', 'org_agenda_add_note',
    'org_agenda_refile', 'org_agenda_archive', 'org_agenda_toggle_archive_tag',
  },
  {
    'Time tracking',
    'org_agenda_clock_in', 'org_agenda_clock_out', 'org_agenda_clock_cancel', 'org_agenda_clock_goto',
    'org_agenda_set_effort',
  },
  { 'Folds', { 'za', 'Toggle fold' }, { 'zM / zR', 'Close / open all folds' } },
}

local symbols = {
  'Calendar symbols',
  { markers.source.Plan, 'SCHEDULED · planned work' },
  { markers.source.Due, 'DEADLINE · due date or reminder' },
  { markers.source.Event, 'Event · active timestamp <...>' },
  { markers.source.Closed, 'CLOSED · when the task closed' },
  { 'blank', 'CLOCK · time worked' },
  { '>', 'Today in the date column' },
  { markers.source.Plan .. ' -1d', 'Scheduled for yesterday' },
  { '[#A]', 'Priority A' },
}

local repeat_modes = {
  'Calendar repeats · Plan and Both',
  { 'Smart', 'Limit frequent repeats in longer views' },
  { 'All', 'Show every occurrence in view' },
  { 'First', 'Show only the date in the timestamp' },
}

local smart_limits = {
  'Smart limits by view length',
  { '+1d', '2+ days · today only' },
  { '+1w / +7d', '8+ days · this week only' },
  { '+1m', '32+ days · this month only' },
}

local state_meanings = {
  NEXT = 'Next action',
  ACTIVE = 'In progress',
  TODO = 'To do',
  WATCH = 'Monitor',
  SOMEDAY = 'Consider later',
  WAITING = 'Waiting for input',
  DONE = 'Completed',
  CANCELLED = 'Cancelled',
}

local function state_legend()
  local section, seen = { 'State initials' }, {}
  for _, value in ipairs(config:get_todo_keywords():all_values()) do
    if not seen[value] then
      local meaning = state_meanings[value]
      table.insert(section, { markers.initial(value), meaning and (value .. ' · ' .. meaning) or value })
      seen[value] = true
    end
  end
  return section
end

function M.content()
  local content = layout.content('agenda', 'Agenda', left, right)
  layout.append_sections(content, 'agenda', { symbols }, { state_legend() })
  vim.list_extend(content, {
    '',
    '  Lists show date symbols after the title, once per source.',
    '  Initials can repeat. Filter by full name, e.g. `todo="NEXT"`.',
    '  Use full category names in filters, even when shortened.',
  })
  layout.append_sections(content, 'agenda', { repeat_modes }, { smart_limits })
  return vim.list_extend(content, {
    '',
    '  Smart uses today even when browsing. Its limits include the first date.',
    '  First hides a series if its start date is outside the view.',
    '  One-off dates, CLOSED and CLOCK are unaffected.',
    '',
    '  __List layouts__',
    '  `Category `  Group by category without file branches.',
    '  `Directory`  Group by path, keeping subtrees across category changes.',
    '  `Flat     `  Sort by TODO state. Entries without a state come last.',
    '',
    '  __Names and parents__',
    '  Files use #+CATEGORY or the filename. index.org names its folder.',
    '  A repeated parent label falls back to the file or folder name.',
    '  Category and Calendar honor inherited :CATEGORY: overrides.',
    '  Hidden parents are skipped. Category also skips other categories.',
    '  [FILE] marks a file match. It holds tasks only in Directory.',
    '  Each branch sorts tasks by state, then lists files and folders.',
    '  Filters still match hidden tags. The calendar stays grouped by date.',
    '  Examples in `:help orgmode-org_agenda_cycle_grouping`',
  })
end

return M
