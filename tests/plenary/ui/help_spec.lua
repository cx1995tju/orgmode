local config = require('orgmode.config')
local helpers = require('tests.plenary.helpers')
local Help = require('orgmode.objects.help')

describe('Org document help', function()
  it('opens grouped help with g? and returns to the original position', function()
    helpers.create_agenda_file({ '* TODO Plan', 'Notes here' })
    local source = vim.api.nvim_get_current_buf()
    vim.api.nvim_win_set_cursor(0, { 2, 3 })
    helpers.with_var(vim.o, 'columns', 120, function()
      vim.cmd('normal g?')
      assert.are.equal('orghelp', vim.bo.filetype)
      assert.is_false(vim.bo.modifiable)
      local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
      assert.matches('Org document', lines[1])
      assert.matches('Close help.*Scroll.*Search', lines[2])
      local text = table.concat(lines, '\n')
      assert.matches('Navigation[^\n]*Tasks', text)
      assert.matches('Headings and lists[^\n]*Dates and planning', text)
      assert.matches('Text objects[^\n]*Time tracking', text)
      assert.matches('Folds and reading[^\n]*Links, code and export', text)
      assert.is_true(vim.fn.search('Schedule task', 'w') > 0)
      vim.cmd('normal q')
      assert.are.equal(source, vim.api.nvim_get_current_buf())
      assert.are.same({ 2, 3 }, vim.api.nvim_win_get_cursor(0))
    end)
  end)

  it('uses one column and wraps long lines on narrow screens', function()
    helpers.create_file({ '* Heading' })
    helpers.with_var(vim.o, 'columns', 40, function()
      vim.cmd('normal g?')
      assert.is_true(vim.wo.wrap)
      assert.is_true(vim.api.nvim_win_get_width(0) <= 38)
      local text = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\n')
      assert.is_nil(text:match('Navigation[^\n]*Tasks'))
      assert.matches('Navigation.*Text objects.*Tasks.*Dates and planning', text)
      vim.api.nvim_feedkeys(vim.keycode('<Esc>'), 'mx', false)
      assert.are.equal('org', vim.bo.filetype)
    end)
  end)

  it('shows direct leader mappings, custom prefixes and aliases while hiding disabled entries', function()
    local mappings = vim.deepcopy(config.mappings)
    mappings.prefix = '<Leader>x'
    mappings.org.org_todo = { '<leader>otc', 'ct' }
    mappings.org.org_refile = false
    mappings.text_objects.inner_heading = 'iH'
    helpers.with_var(vim.g, 'mapleader', ' ', function()
      helpers.with_var(config.opts, 'mappings', mappings, function()
        local text = table.concat(Help.prepare_content('org'), '\n')
        assert.matches('<Space>otc, ct[^\n]*Next TODO state', text)
        assert.matches('<Space>xis[^\n]*Schedule task', text)
        assert.matches('iH[^\n]*Inner heading', text)
        assert.is_nil(text:find('Refile subtree', 1, true))
      end)
    end)
  end)

  it('lists every document and text object mapping once', function()
    local mappings = vim.deepcopy(config.mappings)
    for _, category in ipairs({ 'org', 'text_objects' }) do
      for name in pairs(require('orgmode.config.mappings')[category]) do
        mappings[category][name] = '[' .. name .. ']'
      end
    end
    helpers.with_var(config.opts, 'mappings', mappings, function()
      local text = table.concat(Help.prepare_content('org'), '\n')
      for _, category in ipairs({ 'org', 'text_objects' }) do
        for _, key in pairs(mappings[category]) do
          local _, count = text:gsub(vim.pesc(key), '')
          assert.are.equal(1, count, key)
        end
      end
    end)
  end)
end)
