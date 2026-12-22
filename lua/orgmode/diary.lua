local Calendar = require('orgmode.objects.calendar')
local Date = require('orgmode.objects.date')
local config = require('orgmode.config')
local utils = require('orgmode.utils')

---@class OrgDiary
local Diary = {}

local function directory()
  local path = config.org_diary.directory
  if not path or path == '' then
    utils.echo_warning('Set org_diary.directory to open daily notes')
    return
  end
  return vim.fs.normalize(path)
end

local function entries(dir)
  local dates = {}
  if vim.fn.isdirectory(dir) == 1 then
    for name, kind in vim.fs.dir(dir) do
      local date = name:match('^(%d%d%d%d%-%d%d%-%d%d)%.org$')
      local parsed = date and kind == 'file' and Date.from_string(date)
      if parsed and parsed:format('%Y-%m-%d') == date then
        dates[date] = true
      end
    end
  end
  return dates
end

local function open_date(dir, date)
  local day = date:format('%Y-%m-%d')
  local path = vim.fs.joinpath(dir, day .. '.org')
  if not vim.uv.fs_stat(path) and vim.fn.bufloaded(path) == 0 then
    local id = require('orgmode.org.id').new()
    if id == '' then
      return
    end
    local lines = { ':PROPERTIES:', ':ID: ' .. id, ':END:' }
    local author = config.org_diary.author
    if author and author ~= '' then
      table.insert(lines, '#+AUTHOR: ' .. author)
    end
    vim.list_extend(lines, {
      '#+DATE: ' .. day, '#+TITLE: ' .. day, '#+CATEGORY: ' .. day, '', '* Daily Work',
    })
    vim.fn.mkdir(dir, 'p')
    -- Never overwrite an entry created by another editor in the meantime.
    local fd, err, code = vim.uv.fs_open(path, 'wx', 420)
    if fd then
      local written, write_err = vim.uv.fs_write(fd, table.concat(lines, '\n') .. '\n', 0)
      vim.uv.fs_close(fd)
      if not written then
        return utils.echo_error(write_err)
      end
    elseif code ~= 'EEXIST' then
      return utils.echo_error(err)
    end
  end
  vim.cmd.edit(vim.fn.fnameescape(path))
end

function Diary:open(offset)
  local dir = directory()
  if dir then
    open_date(dir, Date.today():add({ day = tonumber(offset) or 0 }))
  end
end

function Diary:choose()
  local dir = directory()
  if not dir then
    return
  end
  local dates = entries(dir)
  return Calendar.new({
    title = 'Open daily note',
    date = Date.today(),
    on_day = function(day, opts)
      if dates[day:format('%Y-%m-%d')] then
        vim.api.nvim_buf_set_extmark(opts.buf, opts.namespace, opts.line - 1, opts.from - 1, {
          end_col = opts.to,
          hl_group = 'Directory',
          hl_mode = 'combine',
        })
      end
    end,
  }):open():next(function(day)
    if day then
      open_date(dir, day)
    end
  end)
end

function Diary:adjacent(direction)
  local dir = directory()
  if not dir then
    return
  end
  local dates = entries(dir)
  local current = vim.fn.expand('%:t:r')
  if not dates[current] then
    current = Date.today():format('%Y-%m-%d')
  end
  local next_date
  for day in pairs(dates) do
    if direction == 'next' and day > current and (not next_date or day < next_date) then
      next_date = day
    elseif direction == 'previous' and day < current and (not next_date or day > next_date) then
      next_date = day
    end
  end
  if not next_date then
    return utils.echo_info('No ' .. direction .. ' daily note')
  end
  vim.cmd.edit(vim.fn.fnameescape(vim.fs.joinpath(dir, next_date .. '.org')))
end

function Diary:directory()
  local dir = directory()
  if dir then
    vim.fn.mkdir(dir, 'p')
    vim.cmd.edit(vim.fn.fnameescape(dir))
  end
end

return Diary
