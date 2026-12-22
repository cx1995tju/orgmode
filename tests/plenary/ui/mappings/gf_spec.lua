local helpers = require('tests.plenary.helpers')
local orgmode = require('orgmode')
local help = require('orgmode.objects.help')

describe('Org gf mappings', function()
  local mappings = {
    org = { org_open_at_point = 'gf' },
    agenda = { org_agenda_open_at_point = { 'gf', '<prefix>o' } },
  }

  after_each(function()
    pcall(vim.keymap.del, 'n', 'gf')
    vim.cmd('silent! %bw!')
  end)

  it('follows ID links in documents and indexed agenda entries before the global mapping', function()
    local calls = 0
    vim.keymap.set('n', 'gf', function()
      calls = calls + 1
    end)
    local files = helpers.create_agenda_files({
      { filename = 'source.org', content = { '* TODO 查看 [[id:target][AI learning]]' } },
      { filename = 'target.org', content = { '* Learning', ':PROPERTIES:', ':ID: target', ':END:' } },
    }, { mappings = mappings })
    orgmode.files:load():wait()
    helpers.load_file(files['source.org'])
    for _, view in ipairs({ 'org', 'agenda' }) do
      if view == 'agenda' then
        orgmode.agenda:open_by_key('T'):wait()
      end
      assert.matches('gf[^\n]*link', table.concat(help.prepare_content(view), '\n'))
      assert.is_true(vim.fn.search('查看', 'w') > 0)
      vim.cmd('normal gf')
      assert.is_true(vim.fn.search('learning', 'w') > 0)
      vim.cmd('normal gf')
      assert.are.equal('* Learning', vim.api.nvim_get_current_line())
    end
    assert.are.equal(2, calls)
  end)

  it('keeps the global Vimscript mapping available for plain paths and other buffers', function()
    vim.keymap.set('n', 'gf', ':let g:gf_count += 1<CR>')
    vim.g.gf_count = 0
    helpers.create_agenda_file({ '* TODO file.txt' }, { mappings = mappings })
    vim.cmd('normal gf')
    vim.cmd('normal gf')
    assert.are.equal(2, vim.g.gf_count)
    vim.cmd('enew')
    assert.are.equal(0, vim.fn.maparg('gf', 'n', false, true).buffer)
    vim.g.gf_count = nil
  end)

  it('uses native gf without a global mapping and restores the local mapping after a buffer switch', function()
    local path = vim.fn.tempname() .. '.txt'
    vim.fn.writefile({ 'plain text' }, path)
    helpers.create_agenda_file({ '* TODO ' .. path }, { mappings = mappings })
    vim.fn.cursor(1, 8)
    vim.cmd('normal gf')
    assert.are.equal('plain text', vim.api.nvim_get_current_line())
    vim.cmd('buffer #')
    assert.are.equal(1, vim.fn.maparg('gf', 'n', false, true).buffer)
  end)
end)
