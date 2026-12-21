local orgmode = require('orgmode')
local helpers = require('tests.plenary.helpers')
local Date = require('orgmode.objects.date')

local function rows()
  local items = {}
  for _, line in ipairs(orgmode.agenda.views[1]:get_lines()) do
    if line.metadata.agenda_item then
      local text = vim.trim(line:compile().content):gsub('%s+', ' ')
      table.insert(items, text)
    end
  end
  return items
end

local function cycle(mode)
  vim.cmd('normal va')
  assert.matches('%[' .. mode .. '%]', vim.fn.getline(1))
end

describe('Calendar plan and actual records', function()
  for _, source in ipairs({ 'index', 'parsed files' }) do
    it('keeps an open clock and ends overnight records at midnight using ' .. source, function()
      helpers.create_agenda_files({
        {
          filename = 'actual.org',
          content = {
            '#+CATEGORY: actual',
            '* DONE No timestamp',
            '* DONE Closed without time',
            'CLOSED: [2026-02-27 Fri]',
            '* Night',
            ':LOGBOOK:',
            'CLOCK: [2026-02-26 Thu 23:00]--[2026-02-27 Fri 00:00] =>  1:00',
            ':END:',
            '* Work',
            ':LOGBOOK:',
            'CLOCK: [2026-02-27 Fri 09:00]',
            ':END:',
          },
        },
      }, { org_agenda_use_time_grid = false, org_todo_keywords = { 'TODO', '|', 'DONE' } })
      orgmode.files:load():wait()
      local function check()
        helpers.with_var(Date, 'now', function()
          return Date.from_string('2026-02-27 Fri 10:30')
        end, function()
          orgmode.agenda:agenda({ span = 'week', from = Date.from_string('2026-02-23 Mon') }):wait()
          cycle('Actual')
          assert.are.same({
            '02-26 Thu Clock 23:00-24:00 actual Night',
            '> 02-27 Fri Clock 09:00-now actual Work',
            'Closed actual D Closed without time',
          }, rows())
        end)
      end
      if source == 'index' then
        check()
      else
        helpers.with_var(orgmode.files, 'index', nil, check)
      end
    end)

    it('separates completion dates, clock intervals and plans using ' .. source, function()
      local paths = helpers.create_agenda_files({
        {
          filename = 'tasks.org',
          content = {
            '#+CATEGORY: Work',
            '* DONE Fix DPL :review:',
            'CLOSED: <2026-02-27 Fri 09:56> SCHEDULED: <2026-02-25 Wed>',
            ':LOGBOOK:',
            'CLOCK: [2026-02-26 Thu 23:30]--[2026-02-27 Fri 00:20] =>  0:50',
            'CLOCK: [2026-02-25 Wed 16:00]--[2026-02-25 Wed 17:00] =>  1:00',
            ':END:',
            '* DONE Other',
            'SCHEDULED: <2026-02-23 Mon 09:00> CLOSED: [2026-02-24 Tue 10:30] DEADLINE: <2026-02-28 Sat>',
            '* Meeting',
            '<2026-02-22 Sun 14:00>',
            '[2026-02-21 Sat 10:00]',
            '* DONE Archived :ARCHIVE:',
            'CLOSED: [2026-02-21 Sat 13:00]',
          },
        },
      }, {
        org_agenda_use_time_grid = false,
        org_agenda_skip_deadline_if_done = false,
        org_todo_keywords = { 'TODO', '|', 'DONE' },
      })
      orgmode.files:load():wait()
      local function check()
        local agenda = orgmode.agenda
        agenda:agenda({ span = 'month', from = Date.from_string('2026-02-01 Sun') }):wait()
        local plan = {
          '02-22 Sun 14:00 Work Meeting',
          '02-23 Mon 09:00 Work D Other',
          '02-25 Wed Plan Work D Fix DPL',
          '02-28 Sat Due Work D Other',
        }
        assert.are.same(plan, rows())
        cycle('Actual')
        assert.are.same({
          '02-24 Tue Closed 10:30 Work D Other',
          '02-25 Wed Clock 16:00-17:00 Work D Fix DPL',
          '02-26 Thu Clock 23:30-24:00 Work D Fix DPL',
          '02-27 Fri Clock 00:00-00:20 Work D Fix DPL',
          'Closed 09:56 Work D Fix DPL',
        }, rows())
        cycle('Both')
        assert.are.same({
          '02-22 Sun Event 14:00 Work Meeting',
          '02-23 Mon Plan 09:00 Work D Other',
          '02-24 Tue Closed 10:30 Work D Other',
          '02-25 Wed Clock 16:00-17:00 Work D Fix DPL',
          'Plan Work D Fix DPL',
          '02-26 Thu Clock 23:30-24:00 Work D Fix DPL',
          '02-27 Fri Clock 00:00-00:20 Work D Fix DPL',
          'Closed 09:56 Work D Fix DPL',
          '02-28 Sat Due Work D Other',
        }, rows())
        cycle('Plan')
        assert.are.same(plan, rows())
        agenda.filters:parse('review')
        cycle('Actual')
        assert.are.equal(4, #rows())
        vim.fn.search('Closed.*Fix DPL', 'w')
        local filename, line = agenda:_get_jump_target()
        assert.are.equal(vim.uv.fs_realpath(paths['tasks.org']), vim.uv.fs_realpath(filename))
        assert.are.equal(2, line)
        vim.cmd('normal vd')
        assert.are.same({ 'Clock 00:00-00:20 D Fix DPL', 'Closed 09:56 D Fix DPL' }, rows())
        vim.cmd('normal b')
        assert.are.same({ 'Clock 23:30-24:00 D Fix DPL' }, rows())
        assert.are.equal('review', agenda.filters.value)
        agenda:agenda({ span = 'month', from = Date.from_string('2026-02-01 Sun') }):wait()
        assert.matches('%[Plan%]', vim.fn.getline(1))
      end
      if source == 'index' then
        check()
      else
        helpers.with_var(orgmode.files, 'index', nil, check)
      end
    end)
  end
end)
