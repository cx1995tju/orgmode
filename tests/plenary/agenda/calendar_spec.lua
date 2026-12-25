local orgmode = require('orgmode')
local helpers = require('tests.plenary.helpers')
local Date = require('orgmode.objects.date')

local function calendar_labels()
  local days = {}
  for _, line in ipairs(orgmode.agenda.views[1]:get_lines()) do
    if line.metadata.agenda_day then
      table.insert(days, {})
    elseif line.headline then
      days[#days][line.headline:get_title()] = line.metadata.agenda_item.label
    end
  end
  return days
end

describe('Agenda calendar shortcuts', function()
  for _, source in ipairs({ 'index', 'parsed files' }) do
    it('follows only the link under the cursor in calendar and list views using ' .. source, function()
      -- Leader mappings are expanded when the agenda buffer is created.
      if vim.bo.filetype == 'orgagenda' then
        vim.cmd('normal q')
      end
      helpers.create_agenda_files({
        {
          filename = 'links.org',
          content = {
            '* TODO 查看 [[id:first]] 和 [[https://example.org][文档]]',
            Date.today():format('<%Y-%m-%d %a>'),
          },
        },
      })
      orgmode.files:load():wait()
      local function check()
        for _, key in ipairs({ 'a', 'T' }) do
          orgmode.agenda:open_by_key(key):wait()
          local followed = {}
          helpers.with_var(orgmode.agenda.links, 'follow', function(_, url)
            table.insert(followed, url)
            return true
          end, function()
            for _, text in ipairs({ '文档', 'first', '查看' }) do
              assert.is_true(vim.fn.search(text, 'w') > 0)
              vim.api.nvim_feedkeys(' oo', 'mx', false)
            end
          end)
          assert.are.same({ 'https://example.org', 'id:first' }, followed)
          vim.cmd('normal q')
        end
      end
      helpers.with_var(vim.g, 'mapleader', ' ', function()
        if source == 'index' then
          check()
        else
          helpers.with_var(orgmode.files, 'index', nil, check)
        end
      end)
    end)

    it('uses file labels and inherited categories in the calendar using ' .. source, function()
      local day = Date.today()
      local stamp = day:to_wrapped_string(true)
      helpers.create_agenda_files({
        { filename = 'project/index.org', content = { '#+TITLE: Landing', '* Root', stamp } },
        { filename = 'project/dev.org', content = {
          '#+TITLE: Ignored', '* Plain', stamp, '* Parent', ':PROPERTIES:', ':CATEGORY: Lab', ':END:',
          '** Child', stamp,
        } },
        { filename = 'project/plan.org', content = { '#+CATEGORY: Work', '* Review', stamp } },
      }, { org_agenda_use_time_grid = false })
      orgmode.files:load():wait()
      local function check()
        for _, span in ipairs({ 'day', 'week' }) do
          orgmode.agenda:agenda({ span = span, from = day }):wait()
          local labels = {}
          for _, line in ipairs(orgmode.agenda.views[1]:get_lines()) do
            if line.headline then
              labels[line.headline:get_title()] = line.metadata.agenda_item.category_label
            end
          end
          assert.are.same({ Root = 'project', Plain = 'dev.org', Child = 'Lab', Review = 'Work' }, labels)
        end
      end
      if source == 'index' then
        check()
      else
        helpers.with_var(orgmode.files, 'index', nil, check)
      end
    end)

    it('orders every time slot and shows a shared category once using ' .. source, function()
      local day = Date.today()
      local function at(time)
        return day:format('<%Y-%m-%d %a ') .. time .. '>'
      end
      local paths = helpers.create_agenda_files({
        {
          filename = 'slots.org',
          content = {
            '#+CATEGORY: 01-Record',
            '* Work Track',
            at('08:00-09:00'),
            '* 仿真',
            at('14:00-18:00'),
            at('19:00-20:00'),
            '* 开发',
            at('19:00-20:00') .. ' ' .. at('14:00-18:00') .. ' ' .. at('09:30'),
          },
        },
      }, { org_agenda_span = 'day', org_agenda_use_time_grid = false })
      orgmode.files:load():wait()
      local function check()
        local agenda = orgmode.agenda
        agenda:open_by_key('a'):wait()
        assert.are.same({
          day:format('%A %d %B %Y') .. '  ·  01-Record',
          '  ○ 08:00-09:00  Work Track',
          '  ○ 09:30        开发',
          '  ○ 14:00-18:00  仿真',
          '  ○ 14:00-18:00  开发',
          '  ○ 19:00-20:00  仿真',
          '  ○ 19:00-20:00  开发',
        }, vim.api.nvim_buf_get_lines(0, 1, -1, false))
        for _, row in ipairs({ 4, 6, 8 }) do
          vim.api.nvim_win_set_cursor(0, { row, 0 })
          local filename, source_line = agenda:_get_jump_target()
          assert.are.equal(vim.uv.fs_realpath(paths['slots.org']), vim.uv.fs_realpath(filename))
          assert.are.equal(7, source_line)
        end
        local view = agenda.views[1]
        view:rerender_agenda_line(view:get_line(8), view:get_line(5).headline)
        for _, row in ipairs({ 4, 6, 8 }) do
          assert.matches('仿真$', vim.fn.getline(row))
        end
      end
      if source == 'index' then
        check()
      else
        helpers.with_var(orgmode.files, 'index', nil, check)
      end
    end)

    it('aligns calendar titles with short states and optional priorities using ' .. source, function()
      local today = Date.today()
      helpers.create_agenda_files({
        {
          filename = 'status.org',
          content = {
            '* CANCELLED Cancelled task', today:format('<%Y-%m-%d %a 08:00>'),
            '* DONE Finished task', today:format('<%Y-%m-%d %a 09:00>'),
            '* NEXT [#A] Next task', today:format('<%Y-%m-%d %a 10:00>'),
            '* Meeting', today:format('<%Y-%m-%d %a 11:00>'),
          },
        },
      }, {
        org_todo_keywords = { 'NEXT', '|', 'DONE', 'CANCELLED' },
        org_agenda_use_time_grid = false,
      })
      orgmode.files:load():wait()
      local function check()
        orgmode.agenda:agenda({ span = 'day', from = today }):wait()
        assert.are.same({
          '  ○ 08:00  C      Cancelled task',
          '  ○ 09:00  D      Finished task',
          '  ○ 10:00  N [#A] Next task',
          '  ○ 11:00         Meeting',
        }, vim.api.nvim_buf_get_lines(0, 2, -1, false))
        local view = orgmode.agenda.views[1]
        assert.are.equal('CANCELLED', (view:get_line(3).headline:get_todo()))
        assert.are.equal('DONE', (view:get_line(4).headline:get_todo()))
        view:rerender_agenda_line(view:get_line(3), view:get_line(4).headline)
        assert.are.equal('  ○ 08:00  D      Finished task', vim.fn.getline(3))
        view:rerender_agenda_line(view:get_line(5), view:get_line(6).headline)
        assert.are.equal('  ○ 08:00  D Finished task', vim.fn.getline(3))
        assert.are.equal('  ○ 11:00    Meeting', vim.fn.getline(6))
        view:rerender_agenda_line(view:get_line(4), view:get_line(6).headline)
        assert.are.equal('  ○ 08:00  Meeting', vim.fn.getline(3))
        assert.are.equal('  ○ 11:00  Meeting', vim.fn.getline(6))
      end
      if source == 'index' then
        check()
      else
        helpers.with_var(orgmode.files, 'index', nil, check)
      end
    end)

    it('keeps reminders out of the time column for scheduled appointments using ' .. source, function()
      local today = Date.today()
      local function at(time)
        return today:format('<%Y-%m-%d %a ') .. time .. '>'
      end
      local function deadline(days)
        return 'DEADLINE: ' .. today:add({ day = days }):to_wrapped_string(true)
      end
      helpers.create_agenda_files({
        {
          filename = 'record.org',
          content = { '#+CATEGORY: 01-Record', '* Work Track', at('08:00-09:00') },
        },
        {
          filename = 'cmu.org',
          content = {
            '#+CATEGORY: cmu400',
            '* NEXT eth<->cx 测试',
            'SCHEDULED: ' .. at('12:00-13:00') .. ' ' .. deadline(3),
            '* NEXT Review',
            deadline(0) .. ' SCHEDULED: ' .. at('13:00'),
            '* NEXT Report',
            deadline(-2) .. ' SCHEDULED: ' .. at('13:30'),
            '* NEXT RoCEv2 理解',
            at('14:00-18:00'),
          },
        },
      }, { org_agenda_span = 'day', org_agenda_use_time_grid = false, org_todo_keywords = { 'NEXT', '|', 'DONE' } })
      orgmode.files:load():wait()
      local function check()
        orgmode.agenda:open_by_key('a'):wait()
        local scheduled = '  → 12:00-13:00  cmu400     N eth<->cx 测试'
        local function check_rows(reminder)
          assert.are.same({
            '  ○ 08:00-09:00  01-Record    Work Track',
            scheduled .. reminder,
            '  → 13:00        cmu400     N Review [Due today]',
            '  → 13:30        cmu400     N Report [Overdue 2d]',
            '  ○ 14:00-18:00  cmu400     N RoCEv2 理解',
          }, vim.api.nvim_buf_get_lines(0, 2, -1, false))
        end
        check_rows(' [Due in 3d]')
        vim.cmd('normal vD')
        check_rows('')
        vim.cmd('normal vD')
        check_rows(' [Due in 3d]')
      end
      if source == 'index' then
        check()
      else
        helpers.with_var(orgmode.files, 'index', nil, check)
      end
    end)

    it('separates missed plans from deadline reminders using ' .. source, function()
      local today = Date.today()
      local function plan(days)
        return today:subtract({ day = days }):format('SCHEDULED: <%Y-%m-%d %a 14:00-18:00>')
      end
      local function due(days)
        return 'DEADLINE: ' .. today:add({ day = days }):to_wrapped_string(true)
      end
      helpers.create_agenda_files({
        {
          filename = 'plans.org',
          content = {
            '* NEXT 测试', plan(1) .. ' ' .. due(2),
            '* NEXT Review', due(0) .. ' ' .. plan(3),
            '* NEXT Report', plan(4) .. ' ' .. due(-1),
            '* NEXT Call', today:format('DEADLINE: <%Y-%m-%d %a 16:00> ') .. plan(2),
          },
        },
      }, { org_agenda_span = 'day', org_agenda_use_time_grid = false, org_todo_keywords = { 'NEXT', '|', 'DONE' } })
      orgmode.files:load():wait()
      local function check()
        orgmode.agenda:open_by_key('a'):wait()
        local function check_rows(reminder)
          local rows = vim.api.nvim_buf_get_lines(0, 2, -1, false)
          assert.are.equal('  ! 16:00  N Call [Due today · → -2d]', rows[1])
          table.sort(rows)
          assert.are.same({
            '  ! 16:00  N Call [Due today · → -2d]',
            '  → -1d    N 测试' .. reminder,
            '  → -3d    N Review [Due today]',
            '  → -4d    N Report [Overdue 1d]',
          }, rows)
        end
        check_rows(' [Due in 2d]')
        vim.cmd('normal vD')
        check_rows('')
        vim.cmd('normal vD')
        check_rows(' [Due in 2d]')
      end
      if source == 'index' then
        check()
      else
        helpers.with_var(orgmode.files, 'index', nil, check)
      end
    end)

    it('toggles only advance deadline reminders using ' .. source, function()
      local today = Date.today()
      local scheduled = 'SCHEDULED: ' .. today:to_wrapped_string(true)
      local tomorrow = 'DEADLINE: ' .. today:add({ day = 1 }):to_wrapped_string(true)
      helpers.create_agenda_files({
        {
          filename = 'calendar.org',
          content = {
            '* TODO Upcoming', tomorrow,
            '* TODO Scheduled first', scheduled .. ' ' .. tomorrow,
            '* TODO Deadline first', tomorrow .. ' ' .. scheduled,
            '* TODO Due today', 'DEADLINE: ' .. today:to_wrapped_string(true),
            '* TODO Overdue', 'DEADLINE: ' .. today:subtract({ day = 1 }):to_wrapped_string(true),
            '* Meeting', today:to_wrapped_string(true),
          },
        },
      }, { org_agenda_span = 2, org_agenda_use_time_grid = false, org_todo_keywords = { 'TODO', '|', 'DONE' } })
      orgmode.files:load():wait()
      local function check()
        local agenda = orgmode.agenda
        agenda:open_by_key('a'):wait()
        local visible = calendar_labels()
        assert.are.equal('In 1 d.:', visible[1].Upcoming)
        assert.are.equal('Scheduled:', visible[1]['Scheduled first'])
        assert.are.equal('Scheduled:', visible[1]['Deadline first'])
        assert.is_true(vim.fn.search('Scheduled first \\[Due in 1d\\]$', 'nw') > 0)
        assert.is_true(vim.fn.search('Deadline first \\[Due in 1d\\]$', 'nw') > 0)

        vim.cmd('normal vD')
        local hidden = calendar_labels()
        assert.are.same({
          ['Scheduled first'] = 'Scheduled:',
          ['Deadline first'] = 'Scheduled:',
          ['Due today'] = 'Deadline:',
          Overdue = '1 d. ago:',
          Meeting = '',
        }, hidden[1])
        assert.are.same(visible[2], hidden[2])
        assert.are.equal('Deadline:', hidden[2].Upcoming)
        assert.matches('Deadline warnings hidden', vim.fn.getline(1))
        agenda:render()
        assert.are.same(hidden, calendar_labels())
        vim.cmd('normal vD')
        assert.are.same(visible, calendar_labels())
        vim.cmd('normal vD')
        agenda:open_by_key('a'):wait()
        assert.are.same(visible, calendar_labels())
      end
      if source == 'index' then
        assert.is_not_nil(orgmode.files.index.data)
        check()
      else
        helpers.with_var(orgmode.files, 'index', nil, check)
      end
    end)
  end

  it('aligns overview rows across dates and keeps month and day folds through New Year', function()
    local from = Date.from_string('2026-12-21 Mon')
    local paths = helpers.create_agenda_files({
      {
        filename = 'record.org',
        content = { '#+CATEGORY: Record', '* Work Track', '<2026-12-21 Mon 08:00-09:00>' },
      },
      {
        filename = 'cmu.org',
        content = {
          '#+CATEGORY: cmu400',
          '* NEXT 测试',
          'SCHEDULED: <2026-12-21 Mon 14:00-18:00> DEADLINE: <2026-12-24 Thu>',
          '* NEXT Review',
          'DEADLINE: <2027-01-14 Thu 16:00>',
        },
      },
      {
        filename = 'finance.org',
        content = {
          '#+CATEGORY: 财务管理',
          '* 每周记账', 'SCHEDULED: <2026-12-26 Sat>',
          '* 房租', '<2027-01-10 Sun>',
        },
      },
    }, { org_agenda_use_time_grid = false, org_todo_keywords = { 'NEXT', '|', 'DONE' } })
    orgmode.files:load():wait()
    helpers.with_var(Date, 'now', function()
      return from
    end, function()
      local agenda = orgmode.agenda
      local expected = {
        'December 2026',
        '> 12-21 Mon  ○ 08:00-09:00  Record      Work Track',
        '             → 14:00-18:00  cmu400    N 测试 [Due in 3d]',
        '  12-24 Thu  !              cmu400    N 测试',
        '  12-26 Sat  →              财务管理    每周记账',
        'January 2027',
        '  01-10 Sun  ○              财务管理    房租',
        '  01-14 Thu  ! 16:00        cmu400    N Review',
      }
      for _, span in ipairs({ 'month', 'year' }) do
        agenda:agenda({ span = span, from = from }):wait()
        local header = span == 'month' and 'Month  2026-12-21 – 2027-01-20' or 'Year  2026-12-21 – 2027-12-20'
        assert.are.equal(header .. ' [Plan] [Repeats: Smart]', vim.fn.getline(1))
        assert.are.same(expected, vim.api.nvim_buf_get_lines(0, 1, -1, false))
        vim.cmd('normal! 3Gza')
        assert.are.equal(4, vim.fn.foldclosedend(3))
        vim.cmd('normal! zR2Gza')
        assert.are.equal(6, vim.fn.foldclosedend(2))
        vim.cmd('normal! zR8G')
        local filename, line = agenda:_get_jump_target()
        assert.are.equal(vim.uv.fs_realpath(paths['finance.org']), vim.uv.fs_realpath(filename))
        assert.are.equal(4, line)
        agenda:render()
        assert.are.equal(8, vim.fn.line('.'))
        vim.cmd('normal vd')
        assert.matches('10 January 2027', vim.fn.getline(2))
      end
      agenda:agenda({ span = 'week', from = from }):wait()
      assert.are.same({
        expected[2], expected[3], '  12-22 Tue', '  12-23 Wed', expected[4], '  12-25 Fri', expected[5], '  12-27 Sun',
      }, vim.api.nvim_buf_get_lines(0, 1, -1, false))
      local view = agenda.views[1]
      view:rerender_agenda_line(view:get_line(3), view:get_line(3).headline)
      assert.are.equal(expected[3], vim.fn.getline(3))
      assert.are.equal(expected[4], vim.fn.getline(6))

      -- A deadline must not recolor the date, title or TODO state.
      local function highlight_at(row, text)
        local line = view:get_line(row):compile()
        local col = assert(line.content:find(text, 1, true))
        local groups = {}
        for _, hl in ipairs(line.highlights) do
          if hl.range.start_col <= col and (hl.range.end_col < 0 or col < hl.range.end_col) then
            table.insert(groups, hl.hlgroup)
          end
        end
        return groups
      end
      assert.are.same({ '@org.agenda.today' }, highlight_at(2, '12-21'))
      assert.are.same({ '@org.agenda.time' }, highlight_at(3, '14:00'))
      assert.are.same({ '@org.agenda.calendar.category' }, highlight_at(3, 'cmu400'))
      assert.are.same({}, highlight_at(3, '测试'))
      assert.are.same({ '@org.agenda.deadline.upcoming' }, highlight_at(3, '[Due in 3d]'))
      assert.are.same({ '@org.agenda.day' }, highlight_at(6, '12-24'))
      assert.are.same({ '@org.agenda.deadline.marker' }, highlight_at(6, '!'))
      assert.are.same({}, highlight_at(6, '测试'))
      assert.are.same({ '@org.agenda.weekend' }, highlight_at(8, '12-26'))
      assert.are.same({ '@org.agenda.scheduled' }, highlight_at(8, '→'))
      assert.are.same({}, highlight_at(8, '每周记账'))
    end)
  end)

  it('aligns categories by display width and puts grid times in the left column', function()
    local day = Date.today():add({ day = 1 })
    helpers.create_agenda_files({
      { filename = 'a.org', content = { '#+CATEGORY: 研究', '* First', day:format('<%Y-%m-%d %a 08:00-09:00>') } },
      { filename = 'b.org', content = { '#+CATEGORY: AI', '* Second', day:format('<%Y-%m-%d %a 10:00-11:00>') } },
    }, {
      org_agenda_use_time_grid = true,
      org_agenda_time_grid = { type = { 'daily', 'remove-match' }, times = { 800, 900, 1000 } },
    })
    orgmode.files:load():wait()
    orgmode.agenda:agenda({ span = 'day', from = day }):wait()
    assert.are.equal('  ○ 08:00-09:00  研究  First', vim.fn.getline(3))
    assert.matches('^    09:00 ', vim.fn.getline(4))
    assert.are.equal('  ○ 10:00-11:00  AI    Second', vim.fn.getline(5))
  end)

  it('opens shortcut help with h and g? in calendar and list views', function()
    helpers.create_agenda_files({ { filename = 'tasks.org', content = { '* TODO Plan' } } }, {
      org_todo_keywords = { 'NEXT(n)', 'TODO(t)', 'WATCH(w)', 'REVIEW(r)', '|', 'WAITING(i)', 'DONE(d)' },
    })
    orgmode.files:load():wait()
    for _, key in ipairs({ 'a', 'T' }) do
      orgmode.agenda:open_by_key(key):wait()
      local buf = vim.api.nvim_get_current_buf()
      for _, shortcut in ipairs({ 'h', 'g?' }) do
        vim.cmd('normal ' .. shortcut)
        assert.are.equal('orghelp', vim.bo.filetype)
        assert.is_true(vim.fn.search('oo.*Follow Org link under cursor', 'nw') > 0)
        assert.is_true(vim.fn.search('vg.*Lists.*Category', 'nw') > 0)
        assert.is_true(vim.fn.search('vr.*Smart.*All.*First', 'nw') > 0)
        local help = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\n')
        for _, rule in ipairs({
          'Limit frequent repeats in longer views',
          '2+ days · today only', '8+ days · this week only', '32+ days · this month only',
          'Show only the date in the timestamp', 'One-off dates, CLOSED and CLOCK are unaffected.',
        }) do
          assert.is_not_nil(help:find(rule, 1, true), rule)
        end
        assert.is_true(vim.fn.search('va.*Plan.*Actual.*Both', 'nw') > 0)
        assert.is_true(vim.fn.search('vD.*deadline', 'nw') > 0)
        assert.is_true(vim.fn.search('vt.*Show / hide tags', 'nw') > 0)
        for _, pair in ipairs({
          { '→', 'SCHEDULED' }, { '!', 'DEADLINE' }, { '○', 'Event' }, { '✓', 'CLOSED' }, { 'blank', 'CLOCK' },
          { 'N', 'NEXT' }, { 'T', 'TODO' }, { 'W', 'WATCH' }, { 'W', 'WAITING' }, { 'R', 'REVIEW' }, { 'D', 'DONE' },
        }) do
          local pattern = ('`%s *`  %s'):format(pair[1], pair[2])
          assert.is_true(vim.fn.search(pattern, 'nw') > 0, pattern)
        end
        assert.is_true(vim.fn.search('Category.*without file branches', 'nw') > 0)
        assert.is_true(vim.fn.search('Directory.*subtrees', 'nw') > 0)
        assert.is_true(vim.fn.search('Flat.*TODO state', 'nw') > 0)
        assert.is_true(vim.fn.search('index.org', 'nw') > 0)
        vim.cmd('normal q')
        assert.are.equal(buf, vim.api.nvim_get_current_buf())
      end
    end
  end)

  it('groups help by task, fits narrow screens and respects remapped or disabled keys', function()
    local help = require('orgmode.agenda.help')
    local mappings = require('orgmode.config').mappings.agenda
    local overrides = vim.tbl_extend('force', mappings, {
      org_agenda_cycle_repeats = { 'gr', 'zv' },
      org_agenda_clock_in = false,
    })
    helpers.with_var(require('orgmode.config').mappings, 'agenda', overrides, function()
      helpers.with_var(vim.o, 'columns', 120, function()
        local wide = table.concat(help.content(), '\n')
        assert.matches('Calendar[^\n]*Tasks', wide)
        assert.matches('gr, zv[^\n]*Smart', wide)
        assert.is_nil(wide:find('Clock in', 1, true))
      end)
      helpers.with_var(vim.o, 'columns', 50, function()
        local narrow = table.concat(help.content(), '\n')
        assert.is_nil(narrow:match('Calendar[^\n]*Tasks'))
        assert.matches('Calendar.*Filter and navigate.*Tasks.*Time tracking.*Folds', narrow)
      end)
    end)
  end)
end)
