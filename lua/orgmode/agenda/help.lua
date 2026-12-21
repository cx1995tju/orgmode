local config = require('orgmode.config')
local actions = require('orgmode.config.mappings').agenda
local utils = require('orgmode.utils')

local M = {}

local left = {
  { 'Calendar', 'cycle_repeats', 'toggle_deadline_warnings', 'day_view', 'week_view', 'month_view', 'year_view',
    'goto_today', 'goto_date', 'earlier', 'later', 'clockreport_mode' },
  { 'Filter and navigate', 'filter', 'cycle_grouping', 'switch_to', 'goto', 'preview', 'open_at_point', 'redo',
    'show_help', 'quit' },
}

local right = {
  { 'Tasks', 'todo', 'schedule', 'deadline', 'priority', 'priority_up', 'priority_down', 'set_tags', 'add_note',
    'refile', 'archive', 'toggle_archive_tag' },
  { 'Time tracking', 'clock_in', 'clock_out', 'clock_cancel', 'clock_goto', 'set_effort' },
  { 'Folds', { 'za', 'Toggle fold' }, { 'zM / zR', 'Close / open all folds' } },
}

local function shortcut(action)
  if type(action) == 'table' then
    return action[1], action[2]
  end
  local name = 'org_agenda_' .. action
  local keys = config.mappings.agenda[name]
  if type(keys) == 'table' then
    keys = table.concat(keys, ', ')
  end
  if not keys or keys == '' then
    return
  end
  local leader = vim.g.mapleader or '\\'
  local prefix = config.mappings.prefix:gsub('<[Ll]eader>', function()
    return leader == ' ' and '<Space>' or leader
  end)
  return keys:gsub('<prefix>', function() return prefix end), actions[name].help_desc
end

local function column(sections)
  local lines, width = {}, 0
  for _, section in ipairs(sections) do
    local rows, key_width = {}, 0
    for i = 2, #section do
      local keys, description = shortcut(section[i])
      if keys then
        key_width = math.max(key_width, vim.api.nvim_strwidth(keys))
        table.insert(rows, { keys, description })
      end
    end
    if #rows > 0 then
      table.insert(lines, '')
      table.insert(lines, '  __' .. section[1] .. '__')
      width = math.max(width, 2 + vim.api.nvim_strwidth(section[1]))
      for _, row in ipairs(rows) do
        local text = '  `' .. utils.pad_right(row[1], key_width) .. '`  ' .. row[2]
        table.insert(lines, text)
        width = math.max(width, vim.api.nvim_strwidth(text) - 2)
      end
    end
  end
  return lines, width
end

function M.content()
  local content = { '  **Agenda**', '  `q / Esc`  Close help     `j / k`  Scroll' }
  local a, left_width = column(left)
  local b, right_width = column(right)
  if left_width + right_width + 10 > vim.o.columns then
    vim.list_extend(content, a)
    vim.list_extend(content, b)
    return content
  end
  for i = 1, math.max(#a, #b) do
    local row = a[i] or ''
    if b[i] and b[i] ~= '' then
      -- The help syntax conceals the heading and key delimiters.
      local hidden = row:find('^  __') and 4 or (row ~= '' and 2 or 0)
      row = utils.pad_right(row, left_width + hidden + 2) .. b[i]
    end
    table.insert(content, row)
  end
  return content
end

return M
