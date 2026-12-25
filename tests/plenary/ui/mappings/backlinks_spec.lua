local helpers = require('tests.plenary.helpers')
local orgmode = require('orgmode')
local api = vim.api

describe('Backlinks sidebar', function()
  local paths, editor, sidebar, buf

  local function content()
    return table.concat(api.nvim_buf_get_lines(buf, 0, -1, false), '\n')
  end

  local function expect(text)
    assert.is_true(vim.wait(1500, function()
      return content():find(text, 1, true) ~= nil
    end, 10), content())
  end

  local function move(line)
    api.nvim_win_set_cursor(editor, { line, 0 })
    api.nvim_exec_autocmds('CursorMoved', {})
  end

  before_each(function()
    paths = helpers.create_agenda_files({
      { filename = 'target.org', content = {
        ':PROPERTIES:', ':ID: file-id', ':END:', '#+TITLE: 文档',
        '* TODO Parent', ':PROPERTIES:', ':ID: My-ID', ':END:',
        '** Child', 'Body', '* Other',
        '* Categories', ':PROPERTIES:', ':ID: category-id', ':END:',
      } },
      { filename = 'source file.org', content = {
        '#+TITLE: 来源', '* Reading',
        '中文 [[id:my-id::target][参考]] and [[id:MY-ID]]',
        'See [[id:file-id][file]]',
        '[[id:my-idx][wrong]]',
        '  #+begin_src org', '[[id:my-id][code]]', '  #+end_src',
        '# [[id:my-id][comment]]',
      } },
      { filename = 'notes.org', content = {
        '#+TITLE: Notes title', '#+category:  CMU400  ', '[[id:category-id][regular]]',
      } },
      { filename = 'project/index.org', content = {
        '#+CATEGORY: RDMA', '#+TITLE: Project title', '[[id:category-id][named index]]',
      } },
      { filename = 'project/仿真/index.org', content = {
        '#+CATEGORY:   ', '#+TITLE: Index title', '* [[id:category-id][folder index]]',
      } },
      { filename = 'plain.org', content = { '[[id:category-id][plain file]]' } },
    })
    orgmode.files:load():wait()
    helpers.load_file(paths['target.org'])
    editor = api.nvim_get_current_win()
    vim.fn.cursor(10, 1)
    vim.cmd('normal ,olb')
    assert.are.equal(editor, api.nvim_get_current_win())
    sidebar = vim.fn.win_getid(vim.fn.winnr('l'))
    buf = api.nvim_win_get_buf(sidebar)
    assert.are.equal('orgbacklinks', vim.bo[buf].filetype)
    expect('Backlinks (2)')
  end)

  after_each(function()
    vim.cmd('silent! %bw!')
  end)

  it('toggles between the cursor and all file and heading backlinks in outline order', function()
    api.nvim_set_current_win(sidebar)
    vim.cmd('normal a')
    expect('Backlinks (7)  [Document]')
    assert.matches('  File\n.*See file.*%* Parent\n.*中文 参考.*%* Categories\n.*CMU400', content())
    api.nvim_set_current_win(editor)
    move(12)
    vim.wait(120)
    expect('Backlinks (7)  [Document]')
    api.nvim_set_current_win(sidebar)
    vim.cmd('normal a')
    expect('Backlinks (4)')
    assert.is_nil(content():find('[Document]', 1, true))
    assert.is_nil(content():find('See file', 1, true))
  end)

  it('finds nested and unsaved IDs without a file ID and updates the document on edits', function()
    api.nvim_buf_set_lines(0, 0, -1, false, {
      '* No ID', '** Nested', ':PROPERTIES:', ':ID: MY-ID', ':END:',
      '*** Unreferenced', ':PROPERTIES:', ':ID: not-linked', ':END:',
    })
    move(1)
    expect('No ID on heading or file')
    api.nvim_set_current_win(sidebar)
    vim.cmd('normal a')
    expect('Backlinks (2)  [Document]')
    expect('** Nested')
    assert.is_nil(content():find('Unreferenced', 1, true))
    api.nvim_set_current_win(editor)
    api.nvim_buf_set_lines(0, 7, 8, false, { ':ID: category-id' })
    api.nvim_exec_autocmds('TextChanged', {})
    expect('Backlinks (6)  [Document]')
    expect('*** Unreferenced')
  end)

  it('keeps the pinned document across jumps and resumes following the new file', function()
    api.nvim_set_current_win(sidebar)
    vim.cmd('normal pa')
    expect('Backlinks (7)  [Document]  [Pinned]')
    assert.is_true(vim.fn.search('See file', 'w') > 0)
    api.nvim_feedkeys(vim.keycode('<CR>'), 'mx', false)
    assert.are.equal(editor, api.nvim_get_current_win())
    assert.are.same({ 4, #'See ' }, api.nvim_win_get_cursor(0))
    api.nvim_set_current_win(sidebar)
    vim.cmd('normal a')
    expect('Backlinks (2)  [Pinned]')
    vim.cmd('normal a')
    expect('Backlinks (7)  [Document]  [Pinned]')
    vim.cmd('normal p')
    expect('No IDs in document')
  end)

  it('labels references by category, using the parent folder for an uncategorized index', function()
    move(12)
    expect('Backlinks (4)')
    expect('  CMU400\n  3  regular')
    expect('  RDMA\n  3  named index')
    expect('  仿真\n  3  * folder index')
    expect('  plain.org\n  1  plain file')
    api.nvim_set_current_win(sidebar)
    vim.fn.search('^  仿真$', 'w')
    api.nvim_feedkeys(vim.keycode('<CR>'), 'mx', false)
    assert.are.equal(vim.fn.resolve(paths['project/仿真/index.org']), vim.fn.resolve(api.nvim_buf_get_name(0)))
    assert.are.same({ 3, 2 }, api.nvim_win_get_cursor(0))
  end)

  it('follows the nearest ID and falls back to the file, with clean toggle and reopen', function()
    expect('Parent')
    expect('source file.org')
    expect('中文 参考 and id:MY-ID')
    local labels = {}
    local ns = api.nvim_get_namespaces().orgmode_backlinks
    for _, mark in ipairs(api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })) do
      if mark[4].hl_group == 'Special' then
        table.insert(labels, api.nvim_buf_get_text(buf, mark[2], mark[3], mark[2], mark[4].end_col, {})[1])
      end
    end
    assert.are.same({ '参考', 'Parent' }, labels)
    move(11)
    expect('Backlinks (1)')
    expect('See file')
    move(5)
    expect('Backlinks (2)')
    vim.cmd('normal ,olb')
    assert.is_false(api.nvim_buf_is_valid(buf))
    vim.cmd('normal ,olb')
    buf = api.nvim_win_get_buf(vim.fn.win_getid(vim.fn.winnr('l')))
    expect('Backlinks (2)')
  end)

  it('pins while jumping to the precise byte column, and resumes following', function()
    api.nvim_set_current_win(sidebar)
    vim.cmd('normal p')
    expect('[Pinned]')
    vim.cmd('normal! j')
    api.nvim_feedkeys(vim.keycode('<CR>'), 'mx', false)
    assert.are.equal(editor, api.nvim_get_current_win())
    assert.are.equal(vim.fn.resolve(paths['source file.org']), vim.fn.resolve(api.nvim_buf_get_name(0)))
    assert.are.same({ 3, #'中文 [[id:my-id::target][参考]] and ' }, api.nvim_win_get_cursor(0))
    api.nvim_set_current_win(sidebar)
    vim.cmd('normal p')
    expect('No ID')
    vim.cmd('normal q')
    assert.is_false(api.nvim_win_is_valid(sidebar))
  end)

  it('includes unsaved changes and refreshes external edits', function()
    api.nvim_buf_set_lines(0, -1, -1, false, { 'New [[id:my-id][local]]' })
    api.nvim_exec_autocmds('TextChanged', {})
    expect('Backlinks (3)')
    expect('New local')
    vim.fn.writefile({ 'Changed [[id:my-id][external]]' }, paths['source file.org'])
    api.nvim_set_current_win(sidebar)
    vim.cmd('normal r')
    expect('Changed external')
    expect('Backlinks (2)')
    expect('New local')
  end)

  it('clears results when a target changes and does not create an ID', function()
    api.nvim_buf_set_lines(0, 6, 7, false, { ':ID: unknown' })
    api.nvim_exec_autocmds('TextChanged', {})
    expect('No backlinks')
    api.nvim_buf_set_lines(0, 0, -1, false, { '* No ID here' })
    api.nvim_exec_autocmds('TextChanged', {})
    expect('No ID on heading or file')
    assert.are.same({ '* No ID here' }, api.nvim_buf_get_lines(0, 0, -1, false))
  end)

  it('cancels a pending refresh when the sidebar is closed', function()
    api.nvim_set_current_win(sidebar)
    vim.cmd('normal r')
    vim.cmd('normal q')
    vim.wait(100)
    assert.is_false(api.nvim_buf_is_valid(buf))
    assert.are.equal(editor, api.nvim_get_current_win())
    assert.is_false(vim.tbl_contains(vim.fn.getcompletion("", "augroup"), "orgmode_backlinks_" .. buf))
  end)
end)
