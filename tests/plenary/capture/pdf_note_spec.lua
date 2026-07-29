local helpers = require('tests.plenary.helpers')
local pdf_notes = require('orgmode.pdf_notes')

describe('pdf_notes', function()
  describe('find_notes_file', function()
    it('pairs <stem>/<stem>-note.org, then legacy <stem>.org, else default layout', function()
      local dir = vim.fn.fnamemodify(vim.fn.tempname(), ':p:h') .. '/notes_' .. math.random(1e9)
      vim.fn.mkdir(dir .. '/foo', 'p')
      vim.fn.writefile({ '#+TITLE: foo' }, dir .. '/foo/foo-note.org') -- current layout
      vim.fn.writefile({ '#+TITLE: bar' }, dir .. '/bar.org')          -- legacy
      local cfg = { notes_directory = dir }

      assert.matches('/foo/foo%-note%.org$', pdf_notes.find_notes_file('/papers/foo.pdf', cfg, {}))
      assert.matches('/bar%.org$', pdf_notes.find_notes_file('/papers/bar.pdf', cfg, {}))
      -- not present -> derived default layout path (created lazily)
      assert.matches('/baz/baz%-note%.org$', pdf_notes.find_notes_file('/papers/baz.pdf', cfg, {}))
    end)

    it('does NOT pair a sibling index.org as the notes file', function()
      local dir = vim.fn.fnamemodify(vim.fn.tempname(), ':p:h') .. '/notes_' .. math.random(1e9)
      vim.fn.mkdir(dir .. '/qux', 'p')
      vim.fn.writefile({ '#+TITLE: qux' }, dir .. '/qux/index.org') -- index only, no note file
      local cfg = { notes_directory = dir }
      -- falls through to the default layout (index.org is the index, not notes)
      assert.matches('/qux/qux%-note%.org$', pdf_notes.find_notes_file('/papers/qux.pdf', cfg, {}))
    end)
  end)

  describe('ensure_notes_layout', function()
    it('creates <stem>/ with <stem>-note.org and index.org; index links to note by :ID:', function()
      local dir = vim.fn.fnamemodify(vim.fn.tempname(), ':p:h') .. '/notes_' .. math.random(1e9)
      local cfg = { notes_directory = dir, author = 'lemint' }
      local note = pdf_notes.ensure_notes_layout('/papers/相约星期二.pdf', cfg, {})

      assert.matches('/相约星期二/相约星期二%-note%.org$', note)
      assert.equals(1, vim.fn.filereadable(dir .. '/相约星期二/相约星期二-note.org'))
      assert.equals(1, vim.fn.filereadable(dir .. '/相约星期二/index.org'))

      local note_text = table.concat(vim.fn.readfile(dir .. '/相约星期二/相约星期二-note.org'), '\n')
      assert.is_truthy(note_text:find('#+TITLE: 相约星期二-note\n', 1, true))
      assert.is_truthy(note_text:find('#+AUTHOR: lemint\n', 1, true))
      assert.is_truthy(note_text:find('#+NOINHERIT:\n', 1, true))
      assert.matches(':ID: %x', note_text)
      local note_id = note_text:match(':ID: (%S+)')

      local index_text = table.concat(vim.fn.readfile(dir .. '/相约星期二/index.org'), '\n')
      assert.is_truthy(index_text:find('#+TITLE: 相约星期二\n', 1, true)) -- not '-note'
      assert.is_truthy(index_text:find('* Note\n', 1, true))
      assert.is_truthy(index_text:find('id:' .. note_id, 1, true))
    end)

    it('is idempotent (an existing notes file is not rewritten)', function()
      local dir = vim.fn.fnamemodify(vim.fn.tempname(), ':p:h') .. '/notes_' .. math.random(1e9)
      local cfg = { notes_directory = dir, author = 'lemint' }
      pdf_notes.ensure_notes_layout('/papers/p.pdf', cfg, {})
      local before = vim.fn.readfile(dir .. '/p/p-note.org')
      pdf_notes.ensure_notes_layout('/papers/p.pdf', cfg, {})
      assert.are.same(before, vim.fn.readfile(dir .. '/p/p-note.org'))
    end)
  end)

  describe('find_pdf', function()
    it('resolves bare names recursively and strips org-link wrappers', function()
      local dir = vim.fn.fnamemodify(vim.fn.tempname(), ':p:h') .. '/pdfs_' .. math.random(1e9)
      vim.fn.mkdir(dir .. '/nested', 'p')
      vim.fn.writefile({ 'x' }, dir .. '/nested/paper.pdf')
      local cfg = { pdf_directories = { dir } }

      assert.truthy(pdf_notes.find_pdf('paper.pdf', cfg))
      assert.truthy(pdf_notes.find_pdf('[[file:paper.pdf]]', cfg))
      assert.falsy(pdf_notes.find_pdf('nope.pdf', cfg))
    end)
  end)

  describe('build_command', function()
    it('auto-detects sioyek, returns open cmd (+ search cmd when snippet)', function()
      local cmds, eng = pdf_notes.build_command({
        viewer = '/Applications/sioyek.app/Contents/MacOS/sioyek',
        viewer_page_flag = '--page',
        viewer_reuse_flag = '--reuse-window',
      }, '/p.pdf', '42')
      assert.are.same('sioyek', eng)
      -- no snippet -> a single open command
      assert.are.same({
        { '/Applications/sioyek.app/Contents/MacOS/sioyek', '--page', '42', '--reuse-window', '/p.pdf' },
      }, cmds)

      -- snippet -> open command + a follow-up search IPC command
      local cmds2 = pdf_notes.build_command({
        viewer = 'sioyek',
        viewer_page_flag = '--page',
        viewer_reuse_flag = '--reuse-window',
      }, '/p.pdf', '42', '伊凡·伊里奇')
      assert.are.same(2, #cmds2)
      assert.are.same({ 'sioyek', '--page', '42', '--reuse-window', '/p.pdf' }, cmds2[1])
      assert.are.same({ 'sioyek', '--execute-command', 'search', '--execute-command-data', '伊凡·伊里奇' }, cmds2[2])
    end)
  end)
end)

describe('Capture PDF follow', function()
  it('_headline_line_for_page lands on exact then nearest preceding page', function()
    local file = helpers.create_agenda_file({
      '* p.5',
      ':PROPERTIES:',
      ':PAGE: 5',
      ':END:',
      '* p.20',
      ':PROPERTIES:',
      ':PAGE: 20',
      ':END:',
    })
    local Capture = require('orgmode.capture')
    ---@diagnostic disable-next-line: invisible
    assert.are.same(1, Capture:_headline_line_for_page(file, '5'))
    ---@diagnostic disable-next-line: invisible
    assert.are.same(5, Capture:_headline_line_for_page(file, '20'))
    -- 12 -> nearest preceding is page 5 (line 1)
    ---@diagnostic disable-next-line: invisible
    assert.are.same(1, Capture:_headline_line_for_page(file, '12'))
  end)
end)

describe('Capture PDF note page-ordered insertion', function()
  it('_pdf_note_insertion_line returns the first greater-page headline, else appends', function()
    local file = helpers.create_agenda_file({
      '* p.5',
      ':PROPERTIES:',
      ':PAGE: 5',
      ':END:',
      '',
      '* p.20',
      ':PROPERTIES:',
      ':PAGE: 20',
      ':END:',
      '',
    })
    -- file: line 1 = * p.5, line 6 = * p.20, 10 lines total
    local Capture = require('orgmode.capture')
    ---@diagnostic disable-next-line: invisible
    assert.are.same(6, Capture:_pdf_note_insertion_line(file, '12')) -- before p.20
    ---@diagnostic disable-next-line: invisible
    assert.are.same(1, Capture:_pdf_note_insertion_line(file, '3')) -- before p.5
    ---@diagnostic disable-next-line: invisible
    assert.are.same(6, Capture:_pdf_note_insertion_line(file, '5')) -- same page -> after p.5, before p.20
    ---@diagnostic disable-next-line: invisible
    assert.are.same(11, Capture:_pdf_note_insertion_line(file, '25')) -- no greater page -> append (count+1)
    ---@diagnostic disable-next-line: invisible
    assert.are.same(11, Capture:_pdf_note_insertion_line(file, '')) -- non-numeric -> append
  end)

  it('_insert_headline_at_line separates the new headline with one blank line', function()
    local Capture = require('orgmode.capture')
    local bufnr = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, {
      '* p.2',
      ':PROPERTIES:',
      ':PAGE: 2',
      ':END:',
      'body2',
      '',
      '* p.10',
      ':PROPERTIES:',
      ':PAGE: 10',
      ':END:',
      'body10',
    })
    ---@diagnostic disable-next-line: invisible
    Capture:_insert_headline_at_line(bufnr, 7, { -- insert before * p.10 (line 7)
      '* p.5',
      ':PROPERTIES:',
      ':PAGE: 5',
      ':END:',
      '',
    })
    assert.are.same({
      '* p.2',
      ':PROPERTIES:',
      ':PAGE: 2',
      ':END:',
      'body2',
      '',
      '* p.5',
      ':PROPERTIES:',
      ':PAGE: 5',
      ':END:',
      '',
      '* p.10',
      ':PROPERTIES:',
      ':PAGE: 10',
      ':END:',
      'body10',
    }, vim.api.nvim_buf_get_lines(bufnr, 0, -1, false))
  end)

  it('_insert_headline_at_line appends after the header with a blank separator', function()
    local Capture = require('orgmode.capture')
    local bufnr = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, {
      ':PROPERTIES:',
      ':ID: x',
      ':END:',
      '#+TITLE: t',
      '#+NOINHERIT:',
      '',
    })
    ---@diagnostic disable-next-line: invisible
    Capture:_insert_headline_at_line(bufnr, 7, { '* p.1', '', '' }) -- append (count+1 = 7)
    assert.are.same({
      ':PROPERTIES:',
      ':ID: x',
      ':END:',
      '#+TITLE: t',
      '#+NOINHERIT:',
      '',
      '* p.1',
    }, vim.api.nvim_buf_get_lines(bufnr, 0, -1, false))
  end)
end)
