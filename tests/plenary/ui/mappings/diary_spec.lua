local helpers = require('tests.plenary.helpers')
local Date = require('orgmode.objects.date')
local orgmode = require('orgmode')

describe('Daily notes', function()
  local dir
  before_each(function()
    dir = vim.fn.tempname() .. ' daily'
    helpers.create_agenda_file({ '* First' }, {
      org_diary = { directory = dir, author = 'Tester' },
      org_id_method = 'org',
      mappings = { org = {
        org_diary_today = { '<prefix>dd', '<prefix>ndn' },
        org_diary_yesterday = '<prefix>dy',
        org_diary_tomorrow = '<prefix>dt',
        org_diary_next = '<prefix>ndf',
        org_diary_previous = '<prefix>ndb',
        org_diary_choose = '<prefix>ndd',
      } },
    })
  end)

  after_each(function()
    vim.cmd('silent! %bw!')
  end)

  it('creates the daily template only once and opens the adjacent calendar days', function()
    local today = Date.today()
    vim.cmd('normal ,odd')
    local day = today:format('%Y-%m-%d')
    assert.are.equal(day .. '.org', vim.fn.expand('%:t'))
    local path = vim.fs.joinpath(dir, day .. '.org')
    local lines = vim.fn.readfile(path)
    assert.matches('^:ID: .+', lines[2])
    assert.are.equal('#+AUTHOR: Tester', lines[4])
    assert.are.equal('#+CATEGORY: ' .. day, lines[7])
    assert.are.equal('* Daily Work', lines[9])
    vim.cmd('normal ,ody')
    assert.are.equal(today:add({ day = -1 }):format('%Y-%m-%d.org'), vim.fn.expand('%:t'))
    vim.cmd('normal ,odt')
    assert.are.equal(today:add({ day = 1 }):format('%Y-%m-%d.org'), vim.fn.expand('%:t'))
    vim.cmd('normal ,ondn')
    assert.are.same(lines, vim.fn.readfile(path))
  end)

  it('skips gaps and non-diary files without creating extra notes', function()
    vim.fn.mkdir(dir, 'p')
    for _, day in ipairs({ '2026-12-31', '2027-01-03', 'index', '2026-12-32' }) do
      vim.fn.writefile({ '* ' .. day }, vim.fs.joinpath(dir, day .. '.org'))
    end
    helpers.load_file(vim.fs.joinpath(dir, '2026-12-31.org'))
    vim.cmd('normal ,ondf')
    assert.are.equal('2027-01-03.org', vim.fn.expand('%:t'))
    vim.cmd('normal ,ondb')
    assert.are.equal('2026-12-31.org', vim.fn.expand('%:t'))
    assert.are.equal(4, #vim.fn.readdir(dir))
  end)

  it('opens a calendar and leaves files alone on cancellation', function()
    orgmode.diary:open(0)
    local original = vim.api.nvim_get_current_buf()
    vim.cmd('normal ,ondd')
    assert.matches('orgcalendar$', vim.api.nvim_buf_get_name(0))
    vim.api.nvim_feedkeys(vim.keycode('<Esc>'), 'mx', false)
    assert.are.equal(original, vim.api.nvim_get_current_buf())
    assert.are.equal(1, #vim.fn.readdir(dir))
  end)
end)
