local layout = require('orgmode.objects.help_layout')
local M = {}

local left = {
  {
    'Calendar',
    'org_agenda_cycle_repeats', 'org_agenda_toggle_deadline_warnings',
    'org_agenda_day_view', 'org_agenda_week_view', 'org_agenda_month_view', 'org_agenda_year_view',
    'org_agenda_goto_today', 'org_agenda_goto_date', 'org_agenda_earlier', 'org_agenda_later',
    'org_agenda_clockreport_mode',
  },
  {
    'Filter and navigate',
    'org_agenda_filter', 'org_agenda_cycle_grouping', 'org_agenda_switch_to', 'org_agenda_goto',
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

function M.content()
  return layout.content('agenda', 'Agenda', left, right)
end

return M
