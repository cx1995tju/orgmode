local Table = require('orgmode.files.elements.table')
local Duration = require('orgmode.objects.duration')

---@class OrgClockReport
---@field from OrgDate
---@field to OrgDate
---@field table OrgTable
---@field files OrgFiles
local ClockReport = {}

---@param opts { from: OrgDate, to: OrgDate, files: OrgFiles }
---@return OrgClockReport
function ClockReport:new(opts)
  opts = opts or {}
  local data = {}
  data.from = opts.from
  data.to = opts.to
  data.files = opts.files
  setmetatable(data, self)
  self.__index = self
  return data
end

---@param start_line number
---@return OrgTable
function ClockReport:get_table_report(start_line)
  local report = self:generate_report()
  local data = {
    { 'File', 'Headline', 'Time' },
    'hr',
    { '', 'ALL Total time', report.total_duration:to_string() },
    'hr',
  }

  for _, file in ipairs(report.files_with_clocks) do
    table.insert(data, { { value = file.name }, 'File time', file.total_duration:to_string() })
    for _, headline in ipairs(file.headlines) do
      table.insert(data, {
        '',
        { value = headline:get_title(), reference = headline },
        headline:get_logbook():get_total(self.from, self.to):to_string(),
      })
    end
    table.insert(data, 'hr')
  end

  return Table.from_list(data, start_line, 0):compile()
end

function ClockReport:generate_report()
  local total_duration = 0
  local files_with_clocks = {}

  local clocked_map = self.files.index and self.files.index:get_clocked_headlines() or nil

  if clocked_map and next(clocked_map) then
    for filepath, line_nrs in pairs(clocked_map) do
      local orgfile = self.files:load_file_sync(filepath)
      if orgfile then
        local file_clocks = self:_get_clock_report_for_file(orgfile, line_nrs)
        if #file_clocks.headlines > 0 then
          total_duration = total_duration + file_clocks.total_duration.minutes
          table.insert(files_with_clocks, {
            name = orgfile:get_category() .. '.org',
            total_duration = file_clocks.total_duration,
            headlines = file_clocks.headlines,
          })
        end
      end
    end
  elseif not clocked_map then
    for _, orgfile in ipairs(self.files:all()) do
      local file_clocks = self:_get_clock_report_for_file(orgfile)
      if #file_clocks.headlines > 0 then
        total_duration = total_duration + file_clocks.total_duration.minutes
        table.insert(files_with_clocks, {
          name = orgfile:get_category() .. '.org',
          total_duration = file_clocks.total_duration,
          headlines = file_clocks.headlines,
        })
      end
    end
  end

  return {
    total_duration = Duration.from_minutes(total_duration),
    files_with_clocks = files_with_clocks,
  }
end

---@private
---@param orgfile OrgFile
---@param line_nrs? number[]  when provided, only check these headline lines
function ClockReport:_get_clock_report_for_file(orgfile, line_nrs)
  local total_duration = 0
  local headlines = {}

  if line_nrs then
    local line_set = {}
    for _, ln in ipairs(line_nrs) do
      line_set[ln] = true
    end
    for _, headline in ipairs(orgfile:get_headlines()) do
      if line_set[headline:get_range().start_line] then
        local logbook = headline:get_logbook()
        if logbook then
          local minutes = logbook:get_total_minutes(self.from, self.to)
          if minutes > 0 then
            table.insert(headlines, headline)
            total_duration = total_duration + minutes
          end
        end
      end
    end
  else
    for _, headline in ipairs(orgfile:get_headlines()) do
      local logbook = headline:get_logbook()
      if logbook then
        local minutes = logbook:get_total_minutes(self.from, self.to)
        if minutes > 0 then
          table.insert(headlines, headline)
          total_duration = total_duration + minutes
        end
      end
    end
  end

  return {
    headlines = headlines,
    total_duration = Duration.from_minutes(total_duration),
  }
end

return ClockReport
