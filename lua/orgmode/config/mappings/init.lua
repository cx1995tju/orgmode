local m = require('orgmode.config.mappings.map_entry')

-- Let Neovim execute the global mapping (including expr mappings), or its
-- built-in gf. The fallback can open a different buffer or wipe the agenda.
local function fallback_gf()
  local buf = vim.api.nvim_get_current_buf()
  local mapping = vim.fn.maparg('gf', 'n', false, true)
  vim.keymap.del('n', 'gf', { buffer = buf })
  local count = vim.v.count > 0 and tostring(vim.v.count) or ''
  local ok, err = pcall(vim.cmd.normal, count .. 'gf')
  if vim.api.nvim_buf_is_loaded(buf) then
    vim.api.nvim_buf_call(buf, function()
      vim.fn.mapset('n', false, mapping)
    end)
  end
  if not ok then
    error(err, 0)
  end
end

local function diary(action, label, arg)
  return m.action('diary.' .. action, {
    args = arg and { arg } or nil,
    opts = { desc = 'org ' .. label:lower(), help_desc = label },
  })
end

local function open_at_point(action, description)
  return m.action(action, {
    opts = { desc = 'org ' .. description:lower(), help_desc = description },
    handlers = {
      gf = function()
        if require('orgmode').action(action, 'gf') == false then
          fallback_gf()
        end
      end,
    },
  })
end

return {
  global = {
    org_agenda = m.action('agenda.prompt', { opts = { buffer = false, desc = 'org agenda' } }),
    org_capture = m.action('capture.prompt', { opts = { buffer = false, desc = 'org capture' } }),
  },
  agenda = {
    org_agenda_later = m.action(
      'agenda.advance_span',
      { args = { 1 }, opts = { desc = 'org next agenda span', help_desc = 'Next period' } }
    ),
    org_agenda_earlier = m.action(
      'agenda.advance_span',
      { args = { -1 }, opts = { desc = 'org prev agenda span', help_desc = 'Previous period' } }
    ),
    org_agenda_goto_today = m.action(
      'agenda.reset',
      { opts = { desc = 'org goto today', help_desc = 'Today' } }
    ),
    org_agenda_day_view = m.action(
      'agenda.change_span',
      { args = { 'day' }, opts = { desc = 'org day view', help_desc = 'Day view' } }
    ),
    org_agenda_toggle_deadline_warnings = m.action('agenda.toggle_deadline_warnings', {
      opts = {
        desc = 'org toggle deadline warnings',
        help_desc = 'Toggle deadline reminders',
      },
    }),
    org_agenda_cycle_calendar_mode = m.action('agenda.cycle_calendar_mode', {
      opts = {
        desc = 'org cycle calendar mode',
        help_desc = 'Plan → Actual → Both',
      },
    }),
    org_agenda_cycle_repeats = m.action('agenda.cycle_repeats', {
      opts = {
        desc = 'org cycle calendar repeats',
        help_desc = 'Repeats  Smart → All → First',
      },
    }),
    org_agenda_week_view = m.action(
      'agenda.change_span',
      { args = { 'week' }, opts = { desc = 'org week view', help_desc = 'Week view' } }
    ),
    org_agenda_month_view = m.action(
      'agenda.change_span',
      { args = { 'month' }, opts = { desc = 'org month view', help_desc = 'Month view' } }
    ),
    org_agenda_year_view = m.action(
      'agenda.change_span',
      { args = { 'year' }, opts = { desc = 'org year view', help_desc = 'Year view' } }
    ),
    org_agenda_quit = m.action('agenda.quit', { opts = { desc = 'org close agenda', help_desc = 'Close agenda' } }),
    org_agenda_switch_to = m.action(
      'agenda.switch_to_item',
      { opts = { desc = 'org open agenda item here', help_desc = 'Open entry here' } }
    ),
    org_agenda_goto = m.action(
      'agenda.goto_item',
      { opts = { desc = 'org open agenda item in another window', help_desc = 'Open entry in another window' } }
    ),
    org_agenda_goto_date = m.action(
      'agenda.goto_date',
      { opts = { desc = 'org goto date', help_desc = 'Jump to date' } }
    ),
    org_agenda_redo = m.action(
      'agenda.redo',
      { args = { 'mapping' }, opts = { desc = 'org redo', help_desc = 'Refresh agenda' } }
    ),
    org_agenda_todo = m.action(
      'agenda.change_todo_state',
      { opts = { desc = 'org cycle todo state', help_desc = 'Change TODO state' } }
    ),
    org_agenda_clock_in = m.action(
      'agenda.clock_in',
      { opts = { desc = 'org clock in', help_desc = 'Clock in' } }
    ),
    org_agenda_clock_out = m.action(
      'agenda.clock_out',
      { opts = { desc = 'org clock out', help_desc = 'Clock out' } }
    ),
    org_agenda_clock_cancel = m.action(
      'agenda.clock_cancel',
      { opts = { desc = 'org clock cancel', help_desc = 'Cancel clock' } }
    ),
    org_agenda_set_effort = m.action(
      'agenda.set_effort',
      { opts = { desc = 'org set effort', help_desc = 'Set effort estimate' } }
    ),
    org_agenda_clock_goto = m.action(
      'clock.org_clock_goto',
      { opts = { desc = 'org goto active clock item', help_desc = 'Go to running clock' } }
    ),
    org_agenda_clockreport_mode = m.action(
      'agenda.toggle_clock_report',
      { opts = { desc = 'org clockreport mode', help_desc = 'Toggle clock report' } }
    ),
    org_agenda_priority = m.action(
      'agenda.set_priority',
      { opts = { desc = 'org set priority', help_desc = 'Set priority' } }
    ),
    org_agenda_priority_up = m.action(
      'agenda.priority_up',
      { opts = { desc = 'org increase priority', help_desc = 'Raise priority' } }
    ),
    org_agenda_priority_down = m.action(
      'agenda.priority_down',
      { opts = { desc = 'org decrease priority', help_desc = 'Lower priority' } }
    ),
    org_agenda_archive = m.action(
      'agenda.archive',
      { opts = { desc = 'org archive subtree', help_desc = 'Archive subtree' } }
    ),
    org_agenda_toggle_archive_tag = m.action(
      'agenda.toggle_archive_tag',
      { opts = { desc = 'org toggle archive tag', help_desc = 'Toggle ARCHIVE tag' } }
    ),
    org_agenda_set_tags = m.action(
      'agenda.set_tags',
      { opts = { desc = 'org set tags', help_desc = 'Edit tags' } }
    ),
    org_agenda_deadline = m.action(
      'agenda.set_deadline',
      { opts = { desc = 'org deadline', help_desc = 'Set deadline' } }
    ),
    org_agenda_schedule = m.action(
      'agenda.set_schedule',
      { opts = { desc = 'org schedule', help_desc = 'Schedule task' } }
    ),
    org_agenda_cycle_grouping = m.action('agenda.cycle_grouping', {
      opts = {
        desc = 'org cycle agenda grouping',
        help_desc = 'Lists · Category → Directory → Flat',
      },
    }),
    org_agenda_toggle_tags = m.action('agenda.toggle_tags', {
      opts = { desc = 'org toggle agenda tags', help_desc = 'Show / hide tags' },
    }),
    org_agenda_filter = m.action('agenda.filter', {
      opts = {
        desc = 'org filter',
        help_desc = 'Filter tags, categories, props, titles',
      },
    }),
    org_agenda_open_at_point = open_at_point('agenda.open_at_point', 'Follow Org link under cursor'),
    org_agenda_refile = m.action('agenda.refile', {
      opts = {
        desc = 'org refile',
        help_desc = 'Refile subtree',
      },
    }),
    org_agenda_preview = m.action('agenda.preview_item', {
      opts = {
        desc = 'org preview',
        help_desc = 'Preview item',
      },
    }),
    org_agenda_add_note = m.action(
      'agenda.add_note',
      { opts = { desc = 'org add note', help_desc = 'Add note' } }
    ),
    org_agenda_show_help = m.action(
      'org_mappings.show_help',
      { args = { 'agenda' }, opts = { desc = 'org show help', help_desc = 'Show this help' } }
    ),
  },
  capture = {
    org_capture_finalize = m.action(
      'capture.refile',
      { opts = { desc = 'org finalize', help_desc = 'Save to default notes file and close the window' } }
    ),
    org_capture_refile = m.action(
      'capture.refile_to_destination',
      { opts = { desc = 'org refile', help_desc = 'Save to specific destination' } }
    ),
    org_capture_kill = m.action('capture.kill', { opts = { desc = 'org kill', help_desc = 'Close without saving' } }),
    org_capture_show_help = m.action(
      'org_mappings.show_help',
      { args = { 'capture' }, opts = { desc = 'org show help', help_desc = 'Show this help' } }
    ),
  },
  note = {
    org_note_finalize = m.action(
      'capture.closing_note.finish',
      { opts = { desc = 'org finalize note', help_desc = 'Save note and close the window' } }
    ),
    org_note_kill = m.action(
      'capture.closing_note.kill',
      { opts = { desc = 'org kill note', help_desc = 'Close without saving' } }
    ),
  },
  org = {
    org_refile = m.action(
      'capture.refile_headline_to_destination',
      { opts = { desc = 'org refile', help_desc = 'Refile subtree' } }
    ),
    org_timestamp_up_day = m.action(
      'org_mappings.timestamp_up_day',
      { opts = { desc = 'org increase timestamp (day)', help_desc = 'Move date forward one day' } }
    ),
    org_timestamp_down_day = m.action(
      'org_mappings.timestamp_down_day',
      { opts = { desc = 'org decrease timestamp (day)', help_desc = 'Move date back one day' } }
    ),
    org_timestamp_up = m.action('org_mappings.timestamp_up', {
      opts = {
        desc = 'org increase timestamp',
        help_desc = 'Increase field at cursor',
      },
    }),
    org_timestamp_down = m.action('org_mappings.timestamp_down', {
      opts = {
        desc = 'org decrease timestamp',
        help_desc = 'Decrease field at cursor',
      },
    }),
    org_change_date = m.action(
      'org_mappings.change_date',
      { opts = { desc = 'org change date', help_desc = 'Pick date in calendar' } }
    ),
    org_todo = m.action(
      'org_mappings.todo_next_state',
      { opts = { desc = 'org next todo state', help_desc = 'Next TODO state' } }
    ),
    org_todo_prev = m.action(
      'org_mappings.todo_prev_state',
      { opts = { desc = 'org prev todo state', help_desc = 'Previous TODO state' } }
    ),
    org_priority = m.action(
      'org_mappings.set_priority',
      { opts = { desc = 'org cycle priority', help_desc = 'Set priority' } }
    ),
    org_priority_up = m.action(
      'org_mappings.priority_up',
      { opts = { desc = 'org increase priority', help_desc = 'Raise priority' } }
    ),
    org_priority_down = m.action(
      'org_mappings.priority_down',
      { opts = { desc = 'org decrease priority', help_desc = 'Lower priority' } }
    ),
    org_toggle_checkbox = m.action(
      'org_mappings.toggle_checkbox',
      { opts = { desc = 'org toggle checkbox', help_desc = 'Toggle checkbox' } }
    ),
    org_toggle_heading = m.action(
      'org_mappings.toggle_heading',
      { opts = { desc = 'org toggle headline', help_desc = 'Toggle heading' } }
    ),
    org_open_at_point = open_at_point('org_mappings.open_at_point', 'Open link, date or footnote'),
    org_open_or_create_link = m.action('org_mappings.open_or_create_link', {
      opts = { desc = 'org open or create link', help_desc = 'Open or create link' },
    }),
    org_copy_link = m.action('links.copy_link', {
      opts = { desc = 'org copy ID link', help_desc = 'Copy ID link to heading, file or target' },
    }),
    org_paste_link = m.action('links.paste_link', {
      opts = { desc = 'org paste ID link', help_desc = 'Paste copied ID link' },
    }),
    org_toggle_backlinks = m.action('links.toggle_backlinks', {
      opts = { desc = 'Toggle backlinks', help_desc = 'Toggle backlinks sidebar' },
    }),
    org_diary_today = diary('open', 'Today', 0),
    org_diary_yesterday = diary('open', 'Yesterday', -1),
    org_diary_tomorrow = diary('open', 'Tomorrow', 1),
    org_diary_choose = diary('choose', 'Choose date'),
    org_diary_next = diary('adjacent', 'Next existing note', 'next'),
    org_diary_previous = diary('adjacent', 'Previous existing note', 'previous'),
    org_diary_directory = diary('directory', 'Open diary directory'),
    org_open_pdf = m.action(
      'org_mappings.open_pdf',
      { opts = { desc = 'org open pdf', help_desc = 'Open PDF at saved page' } }
    ),
    org_edit_special = m.action(
      'org_mappings.edit_special',
      { opts = { desc = 'org edit special', help_desc = 'Edit source block' } }
    ),
    org_add_note = m.action(
      'org_mappings.add_note',
      { opts = { desc = 'org add note', help_desc = 'Add note' } }
    ),
    org_cycle = m.action('org_mappings.cycle', { opts = { desc = 'org toggle fold', help_desc = 'Cycle local folds' } }),
    org_global_cycle = m.action(
      'org_mappings.global_cycle',
      { opts = { desc = 'org toggle fold (whole file)', help_desc = 'Cycle all folds' } }
    ),
    org_archive_subtree = m.action(
      'org_mappings.archive',
      { opts = { desc = 'org archive subtree', help_desc = 'Archive subtree' } }
    ),
    org_set_tags_command = m.action(
      'org_mappings.set_tags',
      { opts = { desc = 'org set tags', help_desc = 'Edit tags' } }
    ),
    org_toggle_archive_tag = m.action(
      'org_mappings.toggle_archive_tag',
      { opts = { desc = 'org toggle archive tag', help_desc = 'Toggle ARCHIVE tag' } }
    ),
    org_do_promote = m.action(
      'org_mappings.do_promote',
      { opts = { desc = 'org promote headline', help_desc = 'Promote headline' } }
    ),
    org_do_demote = m.action(
      'org_mappings.do_demote',
      { opts = { desc = 'org demote headline', help_desc = 'Demote headline' } }
    ),
    org_promote_subtree = m.action(
      'org_mappings.do_promote',
      { args = { true }, opts = { desc = 'org promote subtree', help_desc = 'Promote whole subtree' } }
    ),
    org_demote_subtree = m.action(
      'org_mappings.do_demote',
      { args = { true }, opts = { desc = 'org demote subtree', help_desc = 'Demote whole subtree' } }
    ),
    org_meta_return = m.action(
      'org_mappings.meta_return',
      { opts = { desc = 'org meta return', help_desc = 'New heading or list item' } }
    ),
    org_insert_heading_respect_content = m.action('org_mappings.insert_heading_respect_content', {
      opts = { desc = 'org insert headline (respect content)', help_desc = 'New heading after subtree' },
    }),
    org_insert_todo_heading = m.action(
      'org_mappings.insert_todo_heading',
      { opts = { desc = 'org insert todo', help_desc = 'New TODO below' } }
    ),
    org_insert_todo_heading_respect_content = m.action('org_mappings.insert_todo_heading_respect_content', {
      opts = { desc = 'org insert todo (respect content)', help_desc = 'New TODO after subtree' },
    }),
    org_move_subtree_up = m.action(
      'org_mappings.move_subtree_up',
      { opts = { desc = 'org move subtree up', help_desc = 'Move subtree up' } }
    ),
    org_move_subtree_down = m.action(
      'org_mappings.move_subtree_down',
      { opts = { desc = 'org move subtree down', help_desc = 'Move subtree down' } }
    ),
    org_export = m.action('org_mappings.export', { opts = { desc = 'org export', help_desc = 'Open export options' } }),
    org_return = m.action('org_mappings.org_return', {
      modes = { 'i' },
      opts = { desc = 'org return', help_desc = 'Return in Insert mode' },
    }),
    org_next_visible_heading = m.action('org_mappings.next_visible_heading', {
      modes = { 'n', 'x' },
      opts = { desc = 'org next visible headline', help_desc = 'Next visible heading' },
    }),
    org_previous_visible_heading = m.action('org_mappings.previous_visible_heading', {
      modes = { 'n', 'x' },
      opts = { desc = 'org prev visible headline', help_desc = 'Previous visible heading' },
    }),
    org_forward_heading_same_level = m.action(
      'org_mappings.forward_heading_same_level',
      { opts = { desc = 'org next headline (same level)', help_desc = 'Next sibling' } }
    ),
    org_backward_heading_same_level = m.action(
      'org_mappings.backward_heading_same_level',
      { opts = { desc = 'org prev headline (same level)', help_desc = 'Previous sibling' } }
    ),
    outline_up_heading = m.action(
      'org_mappings.outline_up_heading',
      { opts = { desc = 'org goto parent headline', help_desc = 'Parent heading' } }
    ),
    org_deadline = m.action(
      'org_mappings.org_deadline',
      { opts = { desc = 'org deadline', help_desc = 'Set deadline' } }
    ),
    org_schedule = m.action(
      'org_mappings.org_schedule',
      { opts = { desc = 'org schedule', help_desc = 'Schedule task' } }
    ),
    org_time_stamp = m.action(
      'org_mappings.org_time_stamp',
      { opts = { desc = 'org timestamp', help_desc = 'Insert active timestamp' } }
    ),
    org_time_stamp_inactive = m.action('org_mappings.org_time_stamp', {
      args = { true },
      opts = { desc = 'org timestamp (inactive)', help_desc = 'Insert inactive timestamp' },
    }),
    org_insert_link = m.action('org_mappings.insert_link', {
      modes = { 'n', 'x' },
      opts = {
        desc = 'org insert link',
        help_desc = 'Insert or edit link',
      },
    }),
    org_store_link = m.action(
      'org_mappings.store_link',
      { opts = { desc = 'org store link', help_desc = 'Store link to heading' } }
    ),
    org_clock_in = m.action(
      'clock.org_clock_in',
      { opts = { desc = 'org clock in', help_desc = 'Clock in' } }
    ),
    org_clock_out = m.action(
      'clock.org_clock_out',
      { opts = { desc = 'org clock out', help_desc = 'Clock out' } }
    ),
    org_clock_cancel = m.action(
      'clock.org_clock_cancel',
      { opts = { desc = 'org clock cancel', help_desc = 'Cancel clock' } }
    ),
    org_clock_goto = m.action(
      'clock.org_clock_goto',
      { opts = { desc = 'org clock goto', help_desc = 'Go to running clock' } }
    ),
    org_set_effort = m.action(
      'clock.org_set_effort',
      { opts = { desc = 'org set effort', help_desc = 'Set effort estimate' } }
    ),
    org_clock_report_recursive = m.action(
      'clock.org_clock_report_recursive',
      { opts = { desc = 'org clock report (recursive)', help_desc = 'Subtree clock report' } }
    ),
    org_clock_report_directory = m.action(
      'clock.org_clock_report_directory',
      { opts = { desc = 'org clock report (directory)', help_desc = 'Directory clock report' } }
    ),
    org_show_help = m.action('org_mappings.show_help', {
      args = { 'org' },
      opts = { desc = 'org show help', help_desc = 'Show this help' },
    }),
    org_babel_tangle = m.action(
      'org_mappings.org_babel_tangle',
      { opts = { desc = 'org tangle', help_desc = 'Tangle current file' } }
    ),
    org_toggle_hide_metadata = m.custom(
      [[<Cmd>lua require('orgmode.colors.highlighter.hide_metadata').toggle()<CR>]],
      {
        opts = {
          desc = 'org hide metadata',
          help_desc = 'Toggle metadata',
        },
      }
    ),
    org_fold_drawers = m.custom(
      [[<Cmd>lua require('orgmode.org.folds').fold_drawers()<CR>]],
      {
        opts = {
          desc = 'org fold drawers',
          help_desc = 'Fold all drawers',
        },
      }
    ),
    org_viewer = m.custom([[<Cmd>lua require('orgmode.org.viewer').open()<CR>]], {
      opts = {
        desc = 'org viewer',
        help_desc = 'Open reading view',
      },
    }),
    org_toggle_timestamp_type = m.action(
      'org_mappings.org_toggle_timestamp_type',
      { opts = { desc = 'org toggle timestamp type', help_desc = 'Toggle active / inactive' } }
    ),
  },
  edit_src = {
    org_edit_src_abort = m.custom(
      [[<Cmd>lua require('orgmode.objects.edit_special').abort()<CR>]],
      { opts = { desc = 'org abort', help_desc = 'Abort edit special buffer changes and discard content' } }
    ),
    org_edit_src_show_help = m.custom(
      [[<Cmd>lua require('orgmode.objects.help').show('edit_src')<CR>]],
      { opts = { desc = 'org show help', help_desc = 'Show this help' } }
    ),
    org_edit_src_save = m.custom(
      [[<Cmd>lua require('orgmode.objects.edit_special'):new():write()<CR>]],
      { opts = { desc = 'org save', help_desc = 'Apply changes from the special buffer to the source Org buffer' } }
    ),
    org_edit_src_save_exit = m.custom(
      [[<Cmd>lua require('orgmode.objects.edit_special'):new():write_end_exit()<CR>]],
      {
        opts = {
          desc = 'org save and exit',
          help_desc = 'Apply changes from the special buffer to the source Org buffer and exit',
        },
      }
    ),
  },
  text_objects = {
    inner_heading = m.text_object('inner_heading', { help_desc = 'Inner heading' }),
    around_heading = m.text_object('around_heading', { help_desc = 'Whole heading' }),
    inner_subtree = m.text_object('inner_subtree', { help_desc = 'Inner subtree' }),
    around_subtree = m.text_object('around_subtree', { help_desc = 'Whole subtree' }),
    inner_heading_from_root = m.text_object(
      'inner_heading_from_root',
      { help_desc = 'Inner heading from root' }
    ),
    around_heading_from_root = m.text_object(
      'around_heading_from_root',
      { help_desc = 'Whole heading from root' }
    ),
    inner_subtree_from_root = m.text_object(
      'inner_subtree_from_root',
      { help_desc = 'Inner subtree from root' }
    ),
    around_subtree_from_root = m.text_object(
      'around_subtree_from_root',
      { help_desc = 'Whole subtree from root' }
    ),
  },
}
