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
---@return number total_minutes, table report_data
function ClockReportRecursive.calculate_file_time(file)
  local total_minutes = 0
  local report_data = {}

  -- Get only top-level headlines (not all headlines)
  local headlines = file:get_top_level_headlines()

  for _, headline in ipairs(headlines) do
    local headline_total, headline_report = ClockReportRecursive.calculate_recursive_time(headline)
    total_minutes = total_minutes + headline_total

    -- Add headline reports
    for _, entry in ipairs(headline_report) do
      table.insert(report_data, entry)
    end
  end

  return total_minutes, report_data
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
  local total_minutes, report_data, title

  if is_file_level then
    -- File level report
    total_minutes, report_data = ClockReportRecursive.calculate_file_time(headline_or_file)
    title = headline_or_file:get_category() or 'File'
  else
    -- Headline level report
    total_minutes, report_data = ClockReportRecursive.calculate_recursive_time(headline_or_file)
    title = headline_or_file:get_title()
  end

  -- State to track show_zero preference
  local show_zero = false

  -- Function to generate display lines
  local function generate_lines(filtered_data, total)
    local lines = {}
    local title_line = string.format('* Clock Report: %s', title)
    table.insert(lines, title_line)
    table.insert(lines, '')
    table.insert(lines, 'Total time: ' .. Duration.from_minutes(total):to_string())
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
    end

    table.insert(lines, '')
    table.insert(lines, 'Press q or Esc to close, z to toggle showing zero-time headlines')
    if show_zero then
      table.insert(lines, '(Showing all headlines)')
    else
      table.insert(lines, '(Hiding headlines with zero time)')
    end

    return lines
  end

  -- Initial display (filtered)
  local filtered_data = filter_zero_times(report_data, show_zero)
  local lines = generate_lines(filtered_data, total_minutes)

  -- Create buffer in memory (no file)
  local bufnr = vim.api.nvim_create_buf(false, true) -- scratch buffer, listed=false
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
  vim.api.nvim_buf_set_option(bufnr, 'modifiable', false)
  vim.api.nvim_buf_set_option(bufnr, 'modified', false)
  vim.api.nvim_buf_set_option(bufnr, 'bufhidden', 'wipe')
  vim.api.nvim_buf_set_option(bufnr, 'buflisted', false)

  -- Calculate window size based on content
  local win_height = math.min(#lines + 2, math.floor(vim.o.lines * 0.8))
  local title_width = 40
  local own_width = 10
  local children_width = 12
  local total_width = 10
  local win_width = title_width + own_width + children_width + total_width + 11 -- 11 for separators and padding
  win_width = math.min(win_width, math.floor(vim.o.columns * 0.9))

  -- Open floating window
  local win_row = math.floor((vim.o.lines - win_height) / 2)
  local win_col = math.floor((vim.o.columns - win_width) / 2)

  local winnr = vim.api.nvim_open_win(bufnr, true, {
    relative = 'editor',
    width = win_width,
    height = win_height,
    row = win_row,
    col = win_col,
    border = config.win_border or 'single',
    style = 'minimal',
  })

  -- Function to refresh display
  local function refresh_display()
    filtered_data = filter_zero_times(report_data, show_zero)
    lines = generate_lines(filtered_data, total_minutes)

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
end

return ClockReportRecursive