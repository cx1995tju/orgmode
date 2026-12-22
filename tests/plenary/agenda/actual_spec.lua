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
  it('keeps a dense work log aligned without repeating source names or daily paths', function()
    local paths = helpers.create_agenda_files({
      {
        filename = 'daily.org',
        content = {
          '#+CATEGORY: daily/2026-06-15',
          '* DONE 面试',
          'CLOSED: [2026-06-16 Tue 11:29]',
          ':LOGBOOK:',
          'CLOCK: [2026-06-15 Mon 16:00]--[2026-06-15 Mon 16:49] =>  0:49',
          ':END:',
          '* rdma',
          ':LOGBOOK:',
          'CLOCK: [2026-06-15 Mon 14:00]--[2026-06-15 Mon 15:36] =>  1:36',
          'CLOCK: [2026-06-15 Mon 10:19]--[2026-06-15 Mon 12:11] =>  1:52',
          ':END:',
        },
      },
      {
        filename = 'project.org',
        content = { '#+CATEGORY: cmu400', '* DONE [#A] Review', 'CLOSED: [2026-06-16 Tue 15:24]' },
      },
      {
        filename = 'long.org',
        content = { '#+CATEGORY: 项目文档/研究资料和阅读笔记/协议', '* Note', '<2026-06-17 Wed 12:00>' },
      },
    }, { org_agenda_use_time_grid = false, org_todo_keywords = { 'NEXT', '|', 'DONE' } })
    orgmode.files:load():wait()
    local agenda = orgmode.agenda
    agenda:agenda({ span = 'month', from = Date.from_string('2026-06-01 Mon') }):wait()
    cycle('Actual')
    assert.are.same({
      '  06-15 Mon    10:19-12:11  daily          rdma',
      '               14:00-15:36                 rdma',
      '               16:00-16:49               D 面试',
      '  06-16 Tue  ✓ 11:29        daily/06-15  D 面试',
      '             ✓ 15:24        cmu400       D Review [#A]',
    }, vim.api.nvim_buf_get_lines(0, 2, -1, false))
    vim.api.nvim_win_set_cursor(0, { 4, 0 })
    local filename, line = agenda:_get_jump_target()
    assert.are.equal(vim.uv.fs_realpath(paths['daily.org']), vim.uv.fs_realpath(filename))
    assert.are.equal(7, line)
    cycle('Both')
    local last = vim.fn.getline('$')
    assert.matches('项目文….*协议', last)
    local title_column = vim.fn.strdisplaywidth(last:match('^(.*)Note$'))
    assert.is_true(title_column <= 48)
    assert.are.equal(title_column, vim.fn.strdisplaywidth(vim.fn.getline(3):match('^(.*)rdma$')))
    agenda.filters:parse('category="daily/2026-06-15"')
    agenda:render()
    assert.are.same({
      '06-15 Mon 10:19-12:11 daily rdma',
      '14:00-15:36 rdma',
      '16:00-16:49 D 面试',
      '06-16 Tue ✓ 11:29 daily/06-15 D 面试',
    }, rows())
  end)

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
            '02-26 Thu 23:00-24:00 actual Night',
            '> 02-27 Fri 09:00-now actual Work',
            '✓ D Closed without time',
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
          '02-22 Sun ○ 14:00 Work Meeting',
          '02-23 Mon → 09:00 Work D Other',
          '02-25 Wed → Work D Fix DPL',
          '02-28 Sat ! Work D Other',
        }
        assert.are.same(plan, rows())
        cycle('Actual')
        assert.are.same({
          '02-24 Tue ✓ 10:30 Work D Other',
          '02-25 Wed 16:00-17:00 Work D Fix DPL',
          '02-26 Thu 23:30-24:00 Work D Fix DPL',
          '02-27 Fri 00:00-00:20 Work D Fix DPL',
          '✓ 09:56 D Fix DPL',
        }, rows())
        cycle('Both')
        assert.are.same({
          '02-22 Sun ○ 14:00 Work Meeting',
          '02-23 Mon → 09:00 Work D Other',
          '02-24 Tue ✓ 10:30 Work D Other',
          '02-25 Wed 16:00-17:00 Work D Fix DPL',
          '→ D Fix DPL',
          '02-26 Thu 23:30-24:00 Work D Fix DPL',
          '02-27 Fri 00:00-00:20 Work D Fix DPL',
          '✓ 09:56 D Fix DPL',
          '02-28 Sat ! Work D Other',
        }, rows())
        cycle('Plan')
        assert.are.same(plan, rows())
        agenda.filters:parse('review')
        cycle('Actual')
        assert.are.equal(4, #rows())
        vim.fn.search('✓.*Fix DPL', 'w')
        local filename, line = agenda:_get_jump_target()
        assert.are.equal(vim.uv.fs_realpath(paths['tasks.org']), vim.uv.fs_realpath(filename))
        assert.are.equal(2, line)
        vim.cmd('normal vd')
        assert.are.same({ '00:00-00:20 D Fix DPL', '✓ 09:56 D Fix DPL' }, rows())
        vim.cmd('normal b')
        assert.are.same({ '23:30-24:00 D Fix DPL' }, rows())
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
