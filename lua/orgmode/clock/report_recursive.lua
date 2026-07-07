local utils = require('orgmode.utils')
local Duration = require('orgmode.objects.duration')
local config = require('orgmode.config')

---@class OrgClockReportRecursive
local ClockReportRecursive = {}

---@param headline OrgHeadline
---@return number total_minutes, table report_data
function ClockReportRecursive.calculate_recursive_time(headline)
  local total_minutes = 0
  local report_data = {
    {
      headline = headline,
      own_time = 0,
      children_time = 0,
      total_time = 0,
    },
  }

  -- Get own clock time
  local logbook = headline:get_logbook()
  if logbook then
    local own_minutes = logbook:get_total_with_active().minutes
    report_data[1].own_time = own_minutes
    total_minutes = total_minutes + own_minutes
  end

  -- Recursively get children's time
  local child_headlines = headline:get_child_headlines()
  for _, child in ipairs(child_headlines) do
    local child_total, child_report = ClockReportRecursive.calculate_recursive_time(child)
    report_data[1].children_time = report_data[1].children_time + child_total
    total_minutes = total_minutes + child_total

    -- Add child reports
    for _, entry in ipairs(child_report) do
      table.insert(report_data, entry)
    end
  end

  report_data[1].total_time = total_minutes

  return total_minutes, report_data
end

---@param file OrgFile
---@return number total_minutes, table report_data, table goal_data, table milestone_data
function ClockReportRecursive.calculate_file_time(file)
  local total_minutes = 0
  local report_data = {}
  local goal_data = {}
  local milestone_data = {}

  -- Get only top-level headlines (not all headlines)
  local headlines = file:get_top_level_headlines()

  for _, headline in ipairs(headlines) do
    local headline_total, headline_report = ClockReportRecursive.calculate_recursive_time(headline)
    total_minutes = total_minutes + headline_total

    -- Add headline reports
    for _, entry in ipairs(headline_report) do
      table.insert(report_data, entry)

      -- Check for goal and milestone tags
      if entry.headline:has_tag('goal') then
        table.insert(goal_data, entry)
      end
      if entry.headline:has_tag('milestone') then
        table.insert(milestone_data, entry)
      end
    end
  end

  return total_minutes, report_data, goal_data, milestone_data
end

---@param str string
---@param display_width number
---@return string
local function pad_to_width(str, display_width)
  local current_width = vim.api.nvim_strwidth(str)
  if current_width >= display_width then
    return str
  end
  return str .. string.rep(' ', display_width - current_width)
end

---@param str string
---@param max_display_width number
---@return string
local function truncate_to_width(str, max_display_width)
  local current_width = vim.api.nvim_strwidth(str)
  if current_width <= max_display_width then
    return str
  end

  -- Truncate character by character until width fits
  local result = ''
  local width = 0
  for i = 1, #str do
    local char = str:sub(i, i)
    local char_width = vim.api.nvim_strwidth(char)
    if width + char_width > max_display_width - 3 then
      break
    end
    result = result .. char
    width = width + char_width
  end
  return result .. '...'
end

---@param report_data table
---@param show_zero boolean
---@return table
local function filter_zero_times(report_data, show_zero)
  if show_zero then
    return report_data
  end

  return vim.tbl_filter(function(entry)
    return entry.total_time > 0
  end, report_data)
end

---@param headline_or_file OrgHeadline | OrgFile
---@param is_file_level boolean
function ClockReportRecursive.show_report(headline_or_file, is_file_level)
  local total_minutes, report_data, goal_data, milestone_data, title

  if is_file_level then
    -- File level report
    total_minutes, report_data, goal_data, milestone_data = ClockReportRecursive.calculate_file_time(headline_or_file)
    title = headline_or_file:get_category() or 'File'
  else
    -- Headline level report
    total_minutes, report_data = ClockReportRecursive.calculate_recursive_time(headline_or_file)
    title = headline_or_file:get_title()
    goal_data = {}
    milestone_data = {}
  end

  -- State to track show_zero preference
  local show_zero = false

  -- Map line numbers to headline entries (for navigation)
  local line_to_headline = {}

  -- Function to generate display lines with multiple tables
  local function generate_lines(filtered_data, filtered_goals, filtered_milestones, total)
    local lines = {}
    line_to_headline = {} -- Reset mapping

    local title_line = string.format('* Clock Report: %s', title)
    table.insert(lines, title_line)
    table.insert(lines, '')
    table.insert(lines, 'Total time: ' .. Duration.from_minutes(total):to_string())
    table.insert(lines, '')

    -- Main file-level table
    table.insert(lines, '** File-level Statistics')
    table.insert(lines, '')

    -- Calculate column widths for table format
    local title_width = 40
    local own_width = 10
    local children_width = 12
    local total_width = 10

    -- Table header
    local header = pad_to_width('Headline', title_width) .. ' | ' ..
                   pad_to_width('Own', own_width) .. ' | ' ..
                   pad_to_width('Children', children_width) .. ' | ' ..
                   pad_to_width('Total', total_width)
    table.insert(lines, header)

    -- Separator line
    local separator = string.rep('─', title_width) .. '─┼─' .. string.rep('─', own_width) .. '─┼─' ..
                      string.rep('─', children_width) .. '─┼─' .. string.rep('─', total_width)
    table.insert(lines, separator)

    -- Base level for indentation
    local base_level = is_file_level and 0 or headline_or_file:get_level()

    -- Add each headline's time in table format
    for _, entry in ipairs(filtered_data) do
      local level = entry.headline:get_level()
      local indent = string.rep('  ', level - base_level)
      local entry_title = entry.headline:get_title()

      -- Truncate title if too long (considering display width)
      local available_title_width = title_width - vim.api.nvim_strwidth(indent)
      local truncated_title = truncate_to_width(entry_title, available_title_width)
      local full_title = indent .. truncated_title

      local own_str = Duration.from_minutes(entry.own_time):to_string()
      local children_str = Duration.from_minutes(entry.children_time):to_string()
      local total_str = Duration.from_minutes(entry.total_time):to_string()

      -- Format as table row with proper padding for Chinese characters
      local line = pad_to_width(full_title, title_width) .. ' | ' ..
                   pad_to_width(own_str, own_width) .. ' | ' ..
                   pad_to_width(children_str, children_width) .. ' | ' ..
                   pad_to_width(total_str, total_width)
      table.insert(lines, line)
      -- Map this line to the headline
      line_to_headline[#lines] = entry.headline
    end

    -- Goal table (only for file-level reports)
    if is_file_level and #filtered_goals > 0 then
      table.insert(lines, '')
      table.insert(lines, '** Goal Headlines')
      table.insert(lines, '')

      -- Goal table header
      local goal_header = pad_to_width('Headline', title_width) .. ' | ' ..
                         pad_to_width('Own', own_width) .. ' | ' ..
                         pad_to_width('Children', children_width) .. ' | ' ..
                         pad_to_width('Total', total_width)
      table.insert(lines, goal_header)
      table.insert(lines, separator)

      -- Add goal headlines
      for _, entry in ipairs(filtered_goals) do
        local level = entry.headline:get_level()
        local indent = string.rep('  ', level - base_level)
        local entry_title = entry.headline:get_title()

        local available_title_width = title_width - vim.api.nvim_strwidth(indent)
        local truncated_title = truncate_to_width(entry_title, available_title_width)
        local full_title = indent .. truncated_title

        local own_str = Duration.from_minutes(entry.own_time):to_string()
        local children_str = Duration.from_minutes(entry.children_time):to_string()
        local total_str = Duration.from_minutes(entry.total_time):to_string()

        local line = pad_to_width(full_title, title_width) .. ' | ' ..
                     pad_to_width(own_str, own_width) .. ' | ' ..
                     pad_to_width(children_str, children_width) .. ' | ' ..
                     pad_to_width(total_str, total_width)
        table.insert(lines, line)
        -- Map this line to the headline
        line_to_headline[#lines] = entry.headline
      end
    end

    -- Milestone table (only for file-level reports)
    if is_file_level and #filtered_milestones > 0 then
      table.insert(lines, '')
      table.insert(lines, '** Milestone Headlines')
      table.insert(lines, '')

      -- Milestone table header
      local milestone_header = pad_to_width('Headline', title_width) .. ' | ' ..
                              pad_to_width('Own', own_width) .. ' | ' ..
                              pad_to_width('Children', children_width) .. ' | ' ..
                              pad_to_width('Total', total_width)
      table.insert(lines, milestone_header)
      table.insert(lines, separator)

      -- Add milestone headlines
      for _, entry in ipairs(filtered_milestones) do
        local level = entry.headline:get_level()
        local indent = string.rep('  ', level - base_level)
        local entry_title = entry.headline:get_title()

        local available_title_width = title_width - vim.api.nvim_strwidth(indent)
        local truncated_title = truncate_to_width(entry_title, available_title_width)
        local full_title = indent .. truncated_title

        local own_str = Duration.from_minutes(entry.own_time):to_string()
        local children_str = Duration.from_minutes(entry.children_time):to_string()
        local total_str = Duration.from_minutes(entry.total_time):to_string()

        local line = pad_to_width(full_title, title_width) .. ' | ' ..
                     pad_to_width(own_str, own_width) .. ' | ' ..
                     pad_to_width(children_str, children_width) .. ' | ' ..
                     pad_to_width(total_str, total_width)
        table.insert(lines, line)
        -- Map this line to the headline
        line_to_headline[#lines] = entry.headline
      end
    end

    table.insert(lines, '')
    table.insert(lines, 'Press q/Esc to close, z to toggle zero-time, Tab/Enter to jump to headline')
    if show_zero then
      table.insert(lines, '(Showing all headlines)')
    else
      table.insert(lines, '(Hiding headlines with zero time)')
    end

    return lines
  end

  -- Initial display (filtered)
  local filtered_data = filter_zero_times(report_data, show_zero)
  local filtered_goals = filter_zero_times(goal_data, show_zero)
  local filtered_milestones = filter_zero_times(milestone_data, show_zero)
  local lines = generate_lines(filtered_data, filtered_goals, filtered_milestones, total_minutes)

  -- Create buffer in memory (no file)
  local bufnr = vim.api.nvim_create_buf(false, true) -- scratch buffer, listed=false
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
  vim.api.nvim_buf_set_option(bufnr, 'modifiable', false)
  vim.api.nvim_buf_set_option(bufnr, 'modified', false)
  vim.api.nvim_buf_set_option(bufnr, 'bufhidden', 'wipe')
  vim.api.nvim_buf_set_option(bufnr, 'buflisted', false)
  vim.api.nvim_buf_set_option(bufnr, 'filetype', 'org')

  -- Calculate window height
  local win_height = math.min(#lines + 1, math.floor(vim.o.lines * 0.4))

  -- Open horizontal split above current window
  vim.cmd('split')
  local winnr = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_buf(winnr, bufnr)
  vim.api.nvim_win_set_height(winnr, win_height)

  -- Helper function to get headline at current cursor position
  local function get_headline_at_cursor()
    local cursor_line = vim.api.nvim_win_get_cursor(winnr)[1]
    return line_to_headline[cursor_line]
  end

  -- Helper function to jump to headline in another window (Tab behavior)
  local function jump_to_headline_in_other_window()
    local target_headline = get_headline_at_cursor()
    if not target_headline then
      return utils.echo_info('No headline at current line')
    end

    -- Find or create another window
    local current_win = vim.api.nvim_get_current_win()
    local all_wins = vim.api.nvim_list_wins()
    local other_win = nil

    -- Find first window that is not the report window
    for _, win in ipairs(all_wins) do
      if win ~= current_win then
        other_win = win
        break
      end
    end

    -- If no other window exists, create a new split
    if not other_win then
      vim.cmd('wincmd p') -- Go to previous window (creates one if needed)
      other_win = vim.api.nvim_get_current_win()
      -- If still in report window, create a new split below
      if other_win == current_win then
        vim.cmd('belowright split')
        other_win = vim.api.nvim_get_current_win()
      end
    end

    -- Switch to the other window and jump to headline
    vim.api.nvim_set_current_win(other_win)
    utils.goto_headline(target_headline)

    -- Return to report window
    vim.api.nvim_set_current_win(current_win)
  end

  -- Helper function to jump to headline and close report (Enter behavior)
  local function jump_to_headline_and_close()
    local target_headline = get_headline_at_cursor()
    if not target_headline then
      return utils.echo_info('No headline at current line')
    end

    -- Close report window first
    vim.api.nvim_win_close(winnr, true)

    -- Jump to headline in current window
    utils.goto_headline(target_headline)
  end

  -- Function to refresh display
  local function refresh_display()
    filtered_data = filter_zero_times(report_data, show_zero)
    filtered_goals = filter_zero_times(goal_data, show_zero)
    filtered_milestones = filter_zero_times(milestone_data, show_zero)
    lines = generate_lines(filtered_data, filtered_goals, filtered_milestones, total_minutes)

    -- Make buffer modifiable temporarily to update content
    vim.api.nvim_buf_set_option(bufnr, 'modifiable', true)
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
    vim.api.nvim_buf_set_option(bufnr, 'modifiable', false)
    vim.api.nvim_buf_set_option(bufnr, 'modified', false)
  end

  -- Add keymaps
  vim.keymap.set('n', 'q', function()
    vim.api.nvim_win_close(winnr, true)
  end, { buffer = bufnr, noremap = true, silent = true })

  vim.keymap.set('n', '<Esc>', function()
    vim.api.nvim_win_close(winnr, true)
  end, { buffer = bufnr, noremap = true, silent = true })

  -- Toggle showing zero-time headlines
  vim.keymap.set('n', 'z', function()
    show_zero = not show_zero
    refresh_display()
  end, { buffer = bufnr, noremap = true, silent = true, desc = 'Toggle showing zero-time headlines' })

  -- Tab: Jump to headline in another window (keep report window open)
  vim.keymap.set('n', '<Tab>', function()
    jump_to_headline_in_other_window()
  end, { buffer = bufnr, noremap = true, silent = true, desc = 'Jump to headline in another window' })

  -- Enter: Jump to headline and close report window
  vim.keymap.set('n', '<CR>', function()
    jump_to_headline_and_close()
  end, { buffer = bufnr, noremap = true, silent = true, desc = 'Jump to headline and close report' })
end

return ClockReportRecursive