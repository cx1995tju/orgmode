local helpers = require('tests.plenary.helpers')
local pdf_notes = require('orgmode.pdf_notes')

describe('pdf_notes', function()
  describe('find_notes_file', function()
    it('pairs by <stem>.org, then <stem>/index.org, else default', function()
      local dir = vim.fn.fnamemodify(vim.fn.tempname(), ':p:h') .. '/notes_' .. math.random(1e9)
      vim.fn.mkdir(dir .. '/foo', 'p')
      vim.fn.mkdir(dir .. '/bar', 'p')
      vim.fn.writefile({ '#+TITLE: foo' }, dir .. '/foo.org')
      vim.fn.writefile({ '#+TITLE: bar' }, dir .. '/bar/index.org')
      local cfg = { notes_directory = dir }

      assert.matches('/foo%.org$', pdf_notes.find_notes_file('/papers/foo.pdf', cfg, {}))
      assert.matches('/bar/index%.org$', pdf_notes.find_notes_file('/papers/bar.pdf', cfg, {}))
      assert.matches('/zzz%.org$', pdf_notes.find_notes_file('/papers/zzz.pdf', cfg, {}))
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
      '* p.5 :pdf:',
      ':PROPERTIES:',
      ':PAGE: 5',
      ':END:',
      '* p.20 :pdf:',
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
