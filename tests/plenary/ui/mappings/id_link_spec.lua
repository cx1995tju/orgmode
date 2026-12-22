local helpers = require('tests.plenary.helpers')
local orgmode = require('orgmode')

describe('Copying and following ID links', function()
  local paths
  before_each(function()
    paths = helpers.create_agenda_files({
      { filename = 'my source.org', content = {
        ':PROPERTIES:', ':ID: file-id', ':END:', '#+TITLE: 我的文档',
        'Intro <<first>> and <<第二个>>',
        '* NEXT [#A] 开发: 测试 :work:tag:',
        'SCHEDULED: <2026-12-21 Mon>',
        '正文 <<a.b+%>> 文字',
        '** TODO Child',
        ':PROPERTIES:', ':CUSTOM_ID: child', ':ID: child-id', ':END:',
      } },
      { filename = 'other.org', content = {
        '* TODO Other [[id:file-id::#child][ID link]] [[file:my source.org::*Child][relative link]]',
        '粘贴',
      } },
    }, {
      org_id_method = 'org',
      org_todo_keywords = { 'NEXT', 'TODO', '|', 'DONE' },
      mappings = {
        org = {
          org_open_at_point = 'gf',
          org_open_or_create_link = '<CR>',
          org_paste_link = { '<prefix>lp', '<leader>lop' },
        },
        agenda = { org_agenda_open_at_point = 'gf' },
      },
    })
    orgmode.files:load():wait()
    helpers.load_file(paths['my source.org'])
  end)

  after_each(function()
    vim.cmd('silent! %bw!')
  end)

  local function paste()
    helpers.load_file(paths['other.org'])
    vim.fn.cursor(2, 4)
    vim.cmd('normal ,lop')
    return vim.api.nvim_get_current_line()
  end

  it('copies a file ID and follows a literal anchor in the file preamble', function()
    vim.fn.cursor(4, 2)
    vim.cmd('normal ,oly')
    assert.are.equal('粘贴[[id:file-id][我的文档]]', paste())
    helpers.load_file(paths['my source.org'])
    vim.fn.search('第二个', 'w')
    vim.cmd('normal ,oly')
    assert.are.equal('粘贴[[id:file-id::第二个][第二个]][[id:file-id][我的文档]]', paste())
    vim.fn.search('第二个', 'w')
    vim.cmd('normal gf')
    assert.are.same({ 5, #'Intro <<first>> and ' }, vim.api.nvim_win_get_cursor(0))
  end)

  it('creates an ID after planning, keeps priority and follows an unsaved target', function()
    vim.fn.cursor(6, 4)
    vim.cmd('normal ,oly')
    local id = orgmode.files:get_closest_headline():get_property('ID', false)
    assert.is_not_nil(id)
    assert.matches('SCHEDULED', vim.fn.getline(7))
    assert.is_true(vim.fn.search(':CREATED:', 'nw') > 0)
    assert.are.equal('粘贴[[id:' .. id .. '][[#A] 开发: 测试]]', paste())
    helpers.load_file(paths['my source.org'])
    vim.fn.search('a[.]b', 'w')
    vim.cmd('normal ,oly')
    assert.is_true(vim.startswith(paste(), '粘贴[[id:' .. id .. '::a.b+%][a.b+%]]'))
    vim.fn.search('a[.]b', 'w')
    vim.cmd('normal gf')
    assert.are.equal('正文 <<a.b+%>> 文字', vim.api.nvim_get_current_line())
  end)

  it('reuses an existing ID across buffers and both paste aliases', function()
    vim.fn.cursor(9, 2)
    vim.cmd('normal ,oly')
    assert.are.equal('粘贴[[id:child-id][Child]]', paste())
    vim.cmd('normal $,olp')
    assert.are.equal('粘贴[[id:child-id][Child]][[id:child-id][Child]]', vim.fn.getline('.'))
    vim.api.nvim_feedkeys(vim.keycode('<CR>'), 'mx', false)
    assert.are.equal('** TODO Child', vim.fn.getline('.'))
  end)

  it('resolves ID and relative file targets from the agenda', function()
    for _, label in ipairs({ 'ID link', 'relative link' }) do
      orgmode.agenda:open_by_key('T'):wait()
      assert.is_true(vim.fn.search(label, 'w') > 0)
      vim.cmd('normal gf')
      assert.are.equal('** TODO Child', vim.fn.getline('.'))
    end
  end)

  it('does not search the source file when the ID is missing', function()
    vim.fn.cursor(9, 1)
    orgmode.links:follow('id:missing::第二个')
    assert.are.equal('** TODO Child', vim.fn.getline('.'))
    orgmode.links:follow('id:file-id::*Child')
    assert.are.equal('** TODO Child', vim.fn.getline('.'))
  end)

  it('creates a relative link for a word and opens the target with Return', function()
    vim.fn.cursor(9, 10)
    vim.api.nvim_feedkeys(vim.keycode('<CR>'), 'mx', false)
    assert.are.equal('** TODO [[./Child.org][Child]]', vim.fn.getline('.'))
    vim.api.nvim_feedkeys(vim.keycode('<CR>'), 'mx', false)
    assert.are.equal('Child.org', vim.fn.expand('%:t'))
  end)
end)
