local orgmode = require('orgmode')
local helpers = require('tests.plenary.helpers')
local Date = require('orgmode.objects.date')

local function open(key)
  orgmode.files:load():wait()
  orgmode.agenda:open_by_key(key):wait()
end

describe('Agenda folds', function()
  it('separates categories, directories, files and nested headlines', function()
    local paths = helpers.create_agenda_files({
      {
        filename = 'a.org',
        content = {
          '#+CATEGORY: Work',
          '* NEXT Parent',
          '** ACTIVE Child',
          '*** NEXT Grandchild',
          '** NEXT Sibling',
          '* NEXT Another',
          '** NEXT Last',
        },
      },
      { filename = 'dev/b.org', content = { '#+CATEGORY: Work', '* NEXT Build' } },
      { filename = 'other.org', content = { '#+CATEGORY: Zoo', '* NEXT Other' } },
    }, {
      org_todo_keywords = { 'NEXT', 'ACTIVE', '|', 'DONE' },
      org_agenda_sorting_strategy = { todo = { 'category-up' } },
    })
    local source_win = vim.api.nvim_get_current_win()
    local source_expr = vim.wo.foldexpr
    open('t')
    assert.are.equal(source_expr, vim.wo[source_win].foldexpr)
    assert.are.equal(0, vim.fn.foldlevel(1))
    assert.are.equal(-1, vim.fn.foldclosed(2))
    vim.cmd('normal! zm')
    assert.are.equal(5, vim.fn.foldclosed(6))
    assert.are.equal(-1, vim.fn.foldclosed(3))
    vim.cmd('normal! zr')
    assert.are.equal(-1, vim.fn.foldclosed(5))
    vim.cmd('normal! 3Gza')
    assert.are.equal(6, vim.fn.foldclosedend(3))
    assert.are.equal(-1, vim.fn.foldclosed(7))
    assert.matches('N Parent .*%(3%)', vim.fn.foldtextresult(3))
    orgmode.agenda:redo('mapping'):wait()
    assert.are.equal(3, vim.fn.foldclosed(5))
    vim.cmd('normal! 3Gzo5Gzc')
    assert.are.equal(6, vim.fn.foldclosedend(5))
    vim.cmd('normal! zM')
    assert.are.equal(9, vim.fn.foldclosedend(2))
    assert.are.equal(11, vim.fn.foldclosedend(10))
    vim.cmd('normal! 2Gzo')
    orgmode.agenda:render()
    assert.are.equal(-1, vim.fn.foldclosed(2))
    assert.are.equal(3, vim.fn.foldclosed(4))
    orgmode.agenda:cycle_grouping()
    assert.is_true(vim.fn.search('dev/$', 'w') > 0)
    local dir = vim.fn.line('.')
    vim.cmd('normal! za')
    assert.are.equal(dir + 2, vim.fn.foldclosedend(dir))
    assert.is_true(vim.fn.search('N Parent$', 'w') > 0)
    orgmode.agenda:switch_to_item()
    assert.are.equal(vim.uv.fs_realpath(paths['a.org']), vim.uv.fs_realpath(vim.api.nvim_buf_get_name(0)))
    assert.are.equal(2, vim.fn.line('.'))
  end)

  it('keeps a folded subtree when a new sibling changes its tree guides', function()
    local lines = { '#+CATEGORY: Work', '* NEXT 设计', '** NEXT Coding', '*** NEXT Note' }
    helpers.create_agenda_files({ { filename = 'plan.org', content = lines } }, {
      org_todo_keywords = { 'NEXT', '|', 'DONE' },
    })
    open('n')
    assert.are.equal('   └─ N Coding', vim.fn.getline(4))
    vim.cmd('normal! 4Gza')
    assert.are.equal(4, vim.fn.foldclosed(5))
    local index = orgmode.files.index
    table.insert(lines, '* NEXT 测试')
    index:rebuild_file(vim.tbl_keys(index.data.files)[1], lines)
    orgmode.agenda:render()
    assert.are.equal('├─ N 设计', vim.fn.getline(3))
    assert.are.equal('│  └─ N Coding', vim.fn.getline(4))
    assert.are.equal(4, vim.fn.foldclosed(5))
    assert.are.equal('└─ N 测试', vim.fn.getline(6))
  end)

  it('opens filtered results and new views without stale file folds', function()
    helpers.create_agenda_files({
      {
        filename = 'ideas.org',
        content = { '#+CATEGORY: Ideas', '#+FILETAGS: :idea:', '* NEXT Plan :idea:', '** NEXT Check :idea:' },
      },
    }, { org_use_tag_inheritance = false, org_todo_keywords = { 'NEXT', '|', 'DONE' } })
    open('O')
    vim.cmd('normal! 3Gza')
    assert.are.equal(4, vim.fn.foldclosedend(3))
    orgmode.agenda.filters:parse('/Check/')
    orgmode.agenda:render()
    assert.are.equal(-1, vim.fn.foldclosed(3))
    assert.are.equal('└─ N Check', vim.fn.getline(3))
    vim.cmd('normal! zM')
    open('n')
    assert.are.equal(-1, vim.fn.foldclosed(3))
    assert.are.equal(2, vim.fn.foldlevel(4))
  end)

  it('keeps adjacent dates, empty days and custom view separators distinct', function()
    local today = Date.today()
    helpers.create_agenda_files({
      {
        filename = 'calendar.org',
        content = {
          '#+CATEGORY: Events',
          '* First :event:',
          today:format('<%Y-%m-%d %a>'),
          '* Second :event:',
          today:add({ day = 1 }):format('<%Y-%m-%d %a>'),
        },
      },
    }, {
      org_agenda_use_time_grid = false,
      org_agenda_custom_commands = {
        x = { types = { { type = 'agenda', org_agenda_span = 3 }, { type = 'tags', match = 'event' } } },
      },
    })
    open('x')
    vim.cmd('normal! zM')
    assert.are.equal(3, vim.fn.foldclosedend(2))
    assert.are.equal(5, vim.fn.foldclosedend(4))
    for row = 6, 8 do
      assert.are.equal(0, vim.fn.foldlevel(row))
    end
    assert.are.equal(11, vim.fn.foldclosedend(9))
    vim.cmd('normal! zR')
    assert.are.equal(-1, vim.fn.foldclosed(3))
    assert.are.equal(-1, vim.fn.foldclosed(10))
  end)
end)
