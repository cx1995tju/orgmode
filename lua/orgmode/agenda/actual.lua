local Date = require('orgmode.objects.date')

-- Bucket records once so a year view does not scan every clock on every day.
local Actual = {}
Actual.__index = Actual

function Actual:new(from, to)
  return setmetatable({
    first = from:start_of('day').timestamp,
    limit = to:start_of('day').timestamp,
    now = Date.now().timestamp,
    days = {},
  }, self)
end

function Actual:_add(headline, kind, date, label)
  local key = date:format('%Y-%m-%d')
  local records = self.days[key] or {}
  table.insert(records, { headline = headline, kind = kind, date = date, label = label })
  self.days[key] = records
end

function Actual:_clock(headline, clock)
  local start, finish = clock.start_time, clock.end_time
  if not start:has_time() or (finish and not finish:has_time()) then
    return
  end
  local first = math.max(start.timestamp, self.first)
  local last = math.min(finish and finish.timestamp or self.now, self.limit)
  if first >= self.limit or last < first or (last == first and first ~= start.timestamp) then
    return
  end

  -- Half-open intervals keep a midnight stop on the preceding day only.
  repeat
    local date = Date.from_timestamp(first, { active = true })
    local midnight = date:start_of('day'):add({ day = 1 }).timestamp
    local stop = math.min(midnight, last)
    local ending = '24:00'
    if stop < midnight then
      ending = finish and finish:format('%H:%M') or 'now'
    end
    date.timestamp_end = stop
    self:_add(headline, 'Clock', date, date:format('%H:%M') .. '-' .. ending)
    first = stop
  until first >= last
end

function Actual:collect(headline)
  local closed = headline:get_closed_date()
  if closed and closed.timestamp >= self.first and closed.timestamp < self.limit then
    local date = Date.from_timestamp(closed.timestamp, { active = true, date_only = closed.date_only })
    self:_add(headline, 'Closed', date, date:format_time())
  end
  for _, clock in ipairs(headline:get_clock_entries()) do
    self:_clock(headline, clock)
  end
end

function Actual:for_day(day)
  return self.days[day:format('%Y-%m-%d')] or {}
end

return Actual
