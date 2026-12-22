local orgmode = require('orgmode')
local helpers = require('tests.plenary.helpers')
local Date = require('orgmode.objects.date')

local function occurrences()
  local rows = {}
  for _, line in ipairs(orgmode.agenda.views[1]:get_lines()) do
    if line.headline then
      local title = line.headline:get_title()
      rows[title] = rows[title] or {}
      table.insert(rows[title], line.metadata.agenda_item.date:format('%Y-%m-%d'))
    end
  end
  return rows
end

local function open(span, from)
  orgmode.agenda:agenda({ span = span, from = from }):wait()
  return occurrences()
end

describe('Calendar repeats', function()
  for _, source in ipairs({ 'index', 'parsed files' }) do
    it('cycles Smart, All and First without losing ordinary timestamps using ' .. source, function()
      local today = Date.today()
      local monday = today:start_of('week')
      local previous = monday:subtract({ week = 1 })
      helpers.create_agenda_files({
        {
          filename = 'daily.org',
          content = {
            '* Routine :focus:',
            previous:format('<%Y-%m-%d %a 08:00-09:00 +1d>'),
            '* Weekly :focus:',
            previous:format('<%Y-%m-%d %a ++1w>'),
            '* Mixed :focus:',
            monday:format('<%Y-%m-%d %a .+1d>'),
            monday:format('<%Y-%m-%d %a 15:00>'),
            '* Other',
            today:to_wrapped_string(true),
          },
        },
      }, { org_agenda_use_time_grid = false, org_agenda_show_future_repeats = true })
      orgmode.files:load():wait()
      local function check()
        local agenda = orgmode.agenda
        open('week', monday)
        agenda.filters:parse('focus')
        agenda:render()
        local smart = occurrences()
        assert.matches('Repeats: Smart', vim.fn.getline(1))
        assert.are.same({ today:format('%Y-%m-%d') }, smart.Routine)
        assert.are.same({ monday:format('%Y-%m-%d') }, smart.Weekly)
        assert.are.same({ monday:format('%Y-%m-%d'), today:format('%Y-%m-%d') }, smart.Mixed)
        vim.cmd('normal vD')
        vim.cmd('normal vr')
        assert.matches('Repeats: All.*warnings hidden', vim.fn.getline(1))
        assert.are.equal(7, #occurrences().Routine)
        assert.are.equal(8, #occurrences().Mixed)
        vim.cmd('normal vr')
        assert.matches('Repeats: First', vim.fn.getline(1))
        -- Monday has both the original repeat and a separate appointment.
        assert.are.same({ Mixed = { monday:format('%Y-%m-%d'), monday:format('%Y-%m-%d') } }, occurrences())
        vim.cmd('normal vr')
        assert.are.same(smart, occurrences())
        assert.are.equal('focus', agenda.filters.value)

        vim.cmd('normal f')
        assert.is_nil(occurrences().Routine)
        vim.cmd('normal vd')
        assert.are.equal(1, #occurrences().Routine)
        vim.cmd('normal vr')
        vim.cmd('normal vw')
        assert.are.equal(7, #occurrences().Routine)
        assert.are.equal(1, #open(7, monday).Routine)
      end
      if source == 'index' then
        assert.is_not_nil(orgmode.files.index.data)
        check()
      else
        helpers.with_var(orgmode.files, 'index', nil, check)
      end
    end)
  end

  it('shows only the written start date in First when browsing a future week', function()
    local monday = Date.today():start_of('week'):add({ week = 1 })
    local friday = monday:add({ day = 4 })
    helpers.create_agenda_files({
      {
        filename = 'new-routine.org',
        content = {
          '* Routine', friday:format('<%Y-%m-%d %a 08:00-09:00 +1d>'),
          '* Ongoing', monday:subtract({ week = 2 }):format('<%Y-%m-%d %a ++1d>'),
        },
      },
    }, { org_agenda_use_time_grid = false, org_agenda_show_future_repeats = true })
    orgmode.files:load():wait()
    assert.are.same({}, open('week', monday))
    vim.cmd('normal vr')
    assert.are.equal(3, #occurrences().Routine)
    assert.are.equal(7, #occurrences().Ongoing)
    vim.cmd('normal vr')
    assert.are.same({ Routine = { friday:format('%Y-%m-%d') } }, occurrences())
    vim.cmd('normal vr')
    assert.are.same({}, occurrences())
  end)

  it('shows the first weekly and monthly planning dates only in range', function()
    local start = Date.today():start_of('year'):add({ year = 1 })
    helpers.create_agenda_files({
      {
        filename = 'new-plans.org',
        content = {
          '* Weekly', start:format('SCHEDULED: <%Y-%m-%d %a 14:00 ++1w>'),
          '* Seven days', start:format('<%Y-%m-%d %a +7d>'),
          '* Monthly', start:format('DEADLINE: <%Y-%m-%d %a .+1m>'),
        },
      },
    }, { org_agenda_use_time_grid = false, org_agenda_show_future_repeats = true })
    orgmode.files:load():wait()
    local first = { start:format('%Y-%m-%d') }
    assert.are.same({}, open('year', start))
    vim.cmd('normal vr')
    vim.cmd('normal vr')
    assert.are.same({ Weekly = first, ['Seven days'] = first, Monthly = first }, occurrences())
  end)

  it('does not carry repeating plans or deadline reminders onto today in First', function()
    local today = Date.today()
    helpers.create_agenda_files({
      {
        filename = 'reminders.org',
        content = {
          '* Earlier', today:subtract({ day = 1 }):format('SCHEDULED: <%Y-%m-%d %a +1d>'),
          '* Later', today:add({ day = 1 }):format('DEADLINE: <%Y-%m-%d %a ++1w>'),
          '* Today', today:format('SCHEDULED: <%Y-%m-%d %a 10:00 .+1d>'),
          '* One-off', today:to_wrapped_string(true),
        },
      },
    }, { org_agenda_use_time_grid = false })
    orgmode.files:load():wait()
    open('day', today)
    vim.cmd('normal vr')
    vim.cmd('normal vr')
    local current = { today:format('%Y-%m-%d') }
    assert.are.same({ Today = current, ['One-off'] = current }, occurrences())
  end)

  it('overrides the configured repeat limit only while All is active', function()
    local today = Date.today()
    helpers.create_agenda_files({
      {
        filename = 'limited.org',
        content = { '* Daily', today:subtract({ day = 4 }):format('<%Y-%m-%d %a 08:00-09:00 ++1d>') },
      },
    }, { org_agenda_use_time_grid = false })
    orgmode.files:load():wait()
    local config = require('orgmode.config')
    helpers.with_var(config.opts, 'org_agenda_show_future_repeats', 'next', function()
      assert.are.same({}, open('day', today))
      vim.cmd('normal vr')
      assert.are.equal(1, #occurrences().Daily)
      assert.matches('08:00%-09:00', vim.fn.getline(3))
      assert.are.equal('next', config.org_agenda_show_future_repeats)
      vim.cmd('normal vr')
      vim.cmd('normal vr')
      assert.are.same({}, occurrences())
    end)
  end)

  it('limits daily, weekly and monthly events to the current period in larger spans', function()
    local today = Date.today()
    local month = today:start_of('month')
    local year = today:start_of('year')
    helpers.create_agenda_files({
      {
        filename = 'year.org',
        content = {
          '* Daily', year:subtract({ day = 1 }):format('<%Y-%m-%d %a +1d>'),
          '* Weekly', today:subtract({ week = 55 }):format('<%Y-%m-%d %a ++1w>'),
          '* Monthly', year:format('<%Y-%m-%d %a .+1m>'),
          '* Yearly', year:format('<%Y-%m-%d %a +1y>'),
          '* Fixed', year:to_wrapped_string(true),
        },
      },
    }, { org_agenda_use_time_grid = false })
    orgmode.files:load():wait()
    local current = { today:format('%Y-%m-%d') }
    local monthly = open('month', month)
    assert.are.same(current, monthly.Daily)
    assert.are.same(current, monthly.Weekly)
    assert.are.same({ month:format('%Y-%m-%d') }, monthly.Monthly)
    local yearly = open('year', year)
    assert.are.same(current, yearly.Daily)
    assert.are.same(current, yearly.Weekly)
    assert.are.same(monthly.Monthly, yearly.Monthly)
    assert.are.same({ year:format('%Y-%m-%d') }, yearly.Yearly)
    assert.are.same(yearly.Yearly, yearly.Fixed)
    vim.cmd('normal vr')
    local all = occurrences()
    assert.are.equal(#year:get_range_until(year:add({ year = 1 })), #all.Daily)
    assert.are.equal(12, #all.Monthly)
    vim.cmd('normal vr')
    assert.are.same({ Fixed = yearly.Fixed, Yearly = yearly.Yearly, Monthly = yearly.Yearly }, occurrences())
  end)
end)
