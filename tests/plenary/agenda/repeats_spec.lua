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
    it('cycles Smart, All and None without losing ordinary timestamps using ' .. source, function()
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
        assert.are.equal(2, #smart.Mixed)
        vim.cmd('normal vD')
        vim.cmd('normal vr')
        assert.matches('Repeats: All.*warnings hidden', vim.fn.getline(1))
        assert.are.equal(7, #occurrences().Routine)
        assert.are.equal(8, #occurrences().Mixed)
        vim.cmd('normal vr')
        assert.matches('Repeats: None', vim.fn.getline(1))
        assert.are.same({ Mixed = { monday:format('%Y-%m-%d') } }, occurrences())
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
    assert.are.same({ Fixed = yearly.Fixed }, occurrences())
  end)
end)
