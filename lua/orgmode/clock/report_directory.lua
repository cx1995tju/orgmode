local utils = require('orgmode.utils')
local Duration = require('orgmode.objects.duration')
local ClockReportRecursive = require('orgmode.clock.report_recursive')

---@class OrgClockReportDirectory
local ClockReportDirectory = {}

---Recursively collect all org files under `dir`.
---@param dir string absolute directory path (no trailing slash)
---@param results? string[]
---@return string[]
local function scan_org_files(dir, results)
  results = results or {}
  local handle = vim.uv.fs_scandir(dir)
  if not handle then
    return results
  end
  while true do
    local name, ftype = vim.uv.fs_scandir_next(handle)
    if not name then
      break
    end
    local full = dir .. '/' .. name
    if ftype == 'directory' then
      scan_org_files(full, results)
    elseif ftype == 'file' and utils.is_org_file(full) then
      table.insert(results, full)
    end
  end
  table.sort(results)
  return results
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

---Compute per-file clock totals for every org file under `dir`.
---@param files OrgFiles
---@param dir string absolute directory path
---@return number grand_total_minutes, table file_entries  -- each: { filename, display_name, total_minutes }
function ClockReportDirectory.calculate_directory_time(files, dir)
  local paths = scan_org_files(dir)
  local file_entries = {}
  local grand_total = 0
  local prefix_len = #dir + 1 -- include trailing '/'

  for _, path in ipairs(paths) do
    local ok, file = pcall(function()
      return files:load_file_sync(path)
    end)
    if ok and file then
      -- calculate_file_time returns (total, report_data, goal_data, milestone_data)
      local total_minutes = ClockReportRecursive.calculate_file_time(file)
      local rel = path:sub(prefix_len + 1) -- strip "dir/"
      table.insert(file_entries, {
        filename = path,
        display_name = rel,
        total_minutes = total_minutes,
      })
      grand_total = grand_total + total_minutes
    end
  end

  return grand_total, file_entries
end

---@param files OrgFiles
---@param dir string absolute directory path
function ClockReportDirectory.show_report(files, dir)
  local grand_total, file_entries = ClockReportDirectory.calculate_directory_time(files, dir)
  local dir_name = vim.fn.fnamemodify(dir, ':~:.')

  local show_zero = false
  local line_to_file = {}

  local function filter_zero_times(entries, show_zero_flag)
    if show_zero_flag then
      return entries
    end
    return vim.tbl_filter(function(entry)
      return entry.total_minutes > 0
    end, entries)
  end

  local function generate_lines(filtered, total)
    local lines = {}
    line_to_file = {}

    table.insert(lines, string.format('* Clock Report (directory): %s', dir_name))
    table.insert(lines, '')
    table.insert(lines, string.format('Files scanned: %d  |  Total time: %s', #filtered, Duration.from_minutes(total):to_string()))
    table.insert(lines, '')

    local name_width = 56
    local total_width = 12

    local header = pad_to_width('File', name_width) .. ' | ' .. pad_to_width('Total', total_width)
    table.insert(lines, header)

    local separator = string.rep('─', name_width) .. '─┼─' .. string.rep('─', total_width)
    table.insert(lines, separator)

    for _, entry in ipairs(filtered) do
      local name = truncate_to_width(entry.display_name, name_width)
      local total_str = Duration.from_minutes(entry.total_minutes):to_string()
      local line = pad_to_width(name, name_width) .. ' | ' .. pad_to_width(total_str, total_width)
      table.insert(lines, line)
      line_to_file[#lines] = entry.filename
    end

    table.insert(lines, '')
    table.insert(lines, 'Press q/Esc to close, z to toggle zero-time, Tab/Enter to open file')
    if show_zero then
      table.insert(lines, '(Showing all files)')
    else
      table.insert(lines, '(Hiding files with zero time)')
    end

    return lines
  end

  local filtered = filter_zero_times(file_entries, show_zero)
  local lines = generate_lines(filtered, grand_total)

  local bufnr = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
  vim.api.nvim_buf_set_option(bufnr, 'modifiable', false)
  vim.api.nvim_buf_set_option(bufnr, 'modified', false)
  vim.api.nvim_buf_set_option(bufnr, 'bufhidden', 'wipe')
  vim.api.nvim_buf_set_option(bufnr, 'buflisted', false)
  vim.api.nvim_buf_set_option(bufnr, 'filetype', 'org')

  local win_height = math.min(#lines + 1, math.floor(vim.o.lines * 0.4))

  vim.cmd('split')
  local winnr = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_buf(winnr, bufnr)
  vim.api.nvim_win_set_height(winnr, win_height)

  local function get_file_at_cursor()
    local cursor_line = vim.api.nvim_win_get_cursor(winnr)[1]
    return line_to_file[cursor_line]
  end

  local function open_file_in_other_window()
    local target = get_file_at_cursor()
    if not target then
      return utils.echo_info('No file at current line')
    end

    local current_win = vim.api.nvim_get_current_win()
    local other_win = nil
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      if win ~= current_win then
        other_win = win
        break
      end
    end

    if not other_win then
      vim.cmd('wincmd p')
      other_win = vim.api.nvim_get_current_win()
      if other_win == current_win then
        vim.cmd('belowright split')
        other_win = vim.api.nvim_get_current_win()
      end
    end

    vim.api.nvim_set_current_win(other_win)
    vim.cmd(string.format('edit %s', vim.fn.fnameescape(target)))
    vim.api.nvim_set_current_win(current_win)
  end

  local function open_file_and_close()
    local target = get_file_at_cursor()
    if not target then
      return utils.echo_info('No file at current line')
    end

    vim.api.nvim_win_close(winnr, true)
    vim.cmd(string.format('edit %s', vim.fn.fnameescape(target)))
  end

  local function refresh_display()
    filtered = filter_zero_times(file_entries, show_zero)
    lines = generate_lines(filtered, grand_total)

    vim.api.nvim_buf_set_option(bufnr, 'modifiable', true)
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
    vim.api.nvim_buf_set_option(bufnr, 'modifiable', false)
    vim.api.nvim_buf_set_option(bufnr, 'modified', false)
  end

  vim.keymap.set('n', 'q', function()
    vim.api.nvim_win_close(winnr, true)
  end, { buffer = bufnr, noremap = true, silent = true })

  vim.keymap.set('n', '<Esc>', function()
    vim.api.nvim_win_close(winnr, true)
  end, { buffer = bufnr, noremap = true, silent = true })

  vim.keymap.set('n', 'z', function()
    show_zero = not show_zero
    refresh_display()
  end, { buffer = bufnr, noremap = true, silent = true, desc = 'Toggle showing zero-time files' })

  vim.keymap.set('n', '<Tab>', function()
    open_file_in_other_window()
  end, { buffer = bufnr, noremap = true, silent = true, desc = 'Open file in another window' })

  vim.keymap.set('n', '<CR>', function()
    open_file_and_close()
  end, { buffer = bufnr, noremap = true, silent = true, desc = 'Open file and close report' })
end

return ClockReportDirectory
