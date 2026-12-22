local layout = require('orgmode.objects.help_layout')
local M = {}

local left = {
  {
    'Navigation',
    'org_previous_visible_heading', 'org_next_visible_heading', 'outline_up_heading',
    'org_backward_heading_same_level', 'org_forward_heading_same_level', 'org_show_help',
  },
  {
    'Headings and lists',
    'org_meta_return', 'org_return', 'org_toggle_heading', 'org_insert_heading_respect_content',
    'org_insert_todo_heading', 'org_insert_todo_heading_respect_content',
    'org_do_promote', 'org_do_demote', 'org_promote_subtree', 'org_demote_subtree',
    'org_move_subtree_up', 'org_move_subtree_down',
  },
  {
    'Text objects',
    'inner_heading', 'around_heading', 'inner_subtree', 'around_subtree',
    'inner_heading_from_root', 'around_heading_from_root', 'inner_subtree_from_root', 'around_subtree_from_root',
    category = 'text_objects',
  },
  {
    'Folds and reading',
    'org_cycle', 'org_global_cycle', 'org_fold_drawers', 'org_toggle_hide_metadata', 'org_viewer',
  },
  {
    'Daily notes',
    'org_diary_today', 'org_diary_yesterday', 'org_diary_tomorrow', 'org_diary_choose',
    'org_diary_previous', 'org_diary_next', 'org_diary_directory',
  },
}

local right = {
  {
    'Tasks',
    'org_todo', 'org_todo_prev', 'org_toggle_checkbox', 'org_priority', 'org_priority_up', 'org_priority_down',
    'org_set_tags_command', 'org_add_note', 'org_refile', 'org_toggle_archive_tag', 'org_archive_subtree',
  },
  {
    'Dates and planning',
    'org_schedule', 'org_deadline', 'org_change_date', 'org_time_stamp', 'org_time_stamp_inactive',
    'org_toggle_timestamp_type', 'org_timestamp_up_day', 'org_timestamp_down_day', 'org_timestamp_up', 'org_timestamp_down',
  },
  {
    'Time tracking',
    'org_clock_in', 'org_clock_out', 'org_clock_cancel', 'org_clock_goto', 'org_set_effort',
    'org_clock_report_recursive', 'org_clock_report_directory',
  },
  {
    'Links, code and export',
    'org_open_at_point', 'org_open_or_create_link', 'org_copy_link', 'org_paste_link',
    'org_insert_link', 'org_store_link', 'org_toggle_backlinks', 'org_open_pdf', 'org_edit_special',
    'org_babel_tangle', 'org_export',
  },
}

function M.content()
  return layout.content('org', 'Org document', left, right)
end

return M
