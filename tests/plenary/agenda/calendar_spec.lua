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
          '  08:00-09:00  Work Track',
          '  09:30        开发',
          '  14:00-18:00  仿真',
          '  14:00-18:00  开发',
          '  19:00-20:00  仿真',
          '  19:00-20:00  开发',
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
        assert.are.equal('In 1 d., Scheduled:', visible[1]['Scheduled first'])
        assert.are.equal('In 1 d., Scheduled:', visible[1]['Deadline first'])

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
    assert.are.equal('  08:00-09:00  研究  First', vim.fn.getline(3))
    assert.matches('^  09:00 ', vim.fn.getline(4))
    assert.are.equal('  10:00-11:00  AI    Second', vim.fn.getline(5))
  end)

  it('opens shortcut help with h and g? in calendar and list views', function()
    helpers.create_agenda_files({ { filename = 'tasks.org', content = { '* TODO Plan' } } })
    orgmode.files:load():wait()
    for _, key in ipairs({ 'a', 'T' }) do
      orgmode.agenda:open_by_key(key):wait()
      local buf = vim.api.nvim_get_current_buf()
      for _, shortcut in ipairs({ 'h', 'g?' }) do
        vim.cmd('normal ' .. shortcut)
        assert.are.equal('orghelp', vim.bo.filetype)
        assert.is_true(vim.fn.search('vr.*Smart.*All.*None', 'nw') > 0)
        assert.is_true(vim.fn.search('vD.*deadline', 'nw') > 0)
        assert.is_true(vim.fn.search('vt.*Show / hide tags', 'nw') > 0)
        assert.is_true(vim.fn.search('Category.*relative path', 'nw') > 0)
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
