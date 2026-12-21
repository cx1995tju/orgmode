local orgmode = require('orgmode')
local helpers = require('tests.plenary.helpers')

local function outline()
  local view = orgmode.agenda.views[1]
  return vim.api.nvim_buf_get_lines(view.bufnr, view.subheader and 2 or 1, -1, false)
end

local function with_source(source, callback)
  orgmode.files:load():wait()
  if source == 'index' then
    assert.is_not_nil(orgmode.files.index.data)
    callback()
  else
    helpers.with_var(orgmode.files, 'index', nil, callback)
  end
end

describe('Agenda dispatcher', function()
  for _, source in ipairs({ 'index', 'parsed files' }) do
    it('opens the calendar and outline views using ' .. source, function()
      local paths = helpers.create_agenda_files({
        {
          filename = 'a.org',
          content = {
            '#+CATEGORY: Tasks',
            '* WATCH Project :warning:',
            'needle in the body',
            '** TODO Hidden bridge',
            '*** NEXT Plan :warning:',
            '**** ACTIVE Ship :warning:',
            'needle in the body',
            '** SOMEDAY Later',
            '* Plain section',
            '** ACTIVE Independent :WARNING:',
            '* DONE Finished :warning:',
            '* WAITING Approval',
            '* WAITING Archived :ARCHIVE:',
            '* CANCELLED Dropped',
            '* NEXT Other',
            os.date('SCHEDULED: <%Y-%m-%d %a>'),
          },
        },
        {
          filename = 'b.org',
          content = { '#+CATEGORY: Remote', '#+FILETAGS: :warning:', '*** NEXT Remote task :warning:' },
        },
        {
          filename = 'c.org',
          content = {
            '#+category: tasks', '#+TITLE: Field notes', '#+FILETAGS: :warning:',
            '** NEXT Review :warning:', '*** ACTIVE Deliver :warning:', 'needle in the body',
          },
        },
      }, {
        org_agenda_span = 'day',
        org_todo_keywords = { 'NEXT', 'ACTIVE', 'TODO', 'WATCH', 'SOMEDAY', 'WAITING', '|', 'DONE', 'CANCELLED' },
        org_use_tag_inheritance = false,
        org_agenda_sorting_strategy = { todo = { 'todo-state-up' }, tags = { 'category-keep' } },
        org_agenda_custom_commands = { x = { description = 'Custom', types = { { type = 'tags', match = 'warning' } } } },
        ui = { input = { use_vim_ui = true } },
      })
      with_source(source, function()
        local keys = vim.tbl_map(function(item)
          return item.key
        end, orgmode.agenda:_build_menu().items)
        assert.are.same({ 'a', 'n', 'A', 't', 'T', 'W', 'O', 'M', 'S' }, keys)

        orgmode.agenda:open_by_key('a'):wait()
        local calendar = orgmode.agenda.views[1]:get_lines()
        assert.matches('^Day%-agenda', calendar[1]:compile().content)
        assert.is_true(calendar[2].metadata.agenda_day:is_today())
        local dated_titles = {}
        for _, line in ipairs(calendar) do
          if line.headline then
            table.insert(dated_titles, (line.headline:get_title()))
          end
        end
        assert.are.same({ 'Other' }, dated_titles)

        local function check(key, expected)
          orgmode.agenda:open_by_key(key):wait()
          assert.are.same(expected, outline(), key)
        end
        check('n', {
          'Tasks:', '  a.org', '    NEXT Plan', '    NEXT Other', '  c.org', '    NEXT Review',
          'Remote:', '  NEXT Remote task',
        })
        check('A', {
          'Tasks:', '  a.org', '    NEXT Plan', '      ACTIVE Ship', '    ACTIVE Independent', '    NEXT Other',
          '  c.org', '    NEXT Review', '      ACTIVE Deliver', 'Remote:', '  NEXT Remote task',
        })
        check('t', {
          'Tasks:', '  a.org', '    WATCH Project', '      NEXT Plan', '        ACTIVE Ship', '      SOMEDAY Later',
          '    ACTIVE Independent', '    NEXT Other', '  c.org', '    NEXT Review', '      ACTIVE Deliver',
          'Remote:', '  NEXT Remote task',
        })
        orgmode.agenda.filters:parse([[/Project\|Ship/]])
        orgmode.agenda:render()
        assert.are.same({ 'Tasks:', '  WATCH Project', '    ACTIVE Ship' }, outline())
        check('T', {
          'Tasks:', '  a.org', '    WATCH Project', '      TODO Hidden bridge', '        NEXT Plan',
          '          ACTIVE Ship', '      SOMEDAY Later', '    ACTIVE Independent', '    WAITING Approval',
          '    NEXT Other', '  c.org', '    NEXT Review', '      ACTIVE Deliver', 'Remote:', '  NEXT Remote task',
        })
        local tag_matches = {
          'Tasks:', '  a.org', '    WATCH Project', '      NEXT Plan', '        ACTIVE Ship', '    DONE Finished',
          '  [FILE] c.org — Field notes', '    NEXT Review', '      ACTIVE Deliver',
          'Remote:', '  [FILE] b', '    NEXT Remote task',
        }
        local warnings = vim.deepcopy(tag_matches)
        table.insert(warnings, 6, '    ACTIVE Independent')
        check('W', warnings)
        check('x', tag_matches)

        local query = 'warning'
        helpers.with_var(vim.ui, 'input', function(_, done)
          done(query)
        end, function()
          check('M', tag_matches)
          query = 'needle'
          check('S', { 'Tasks:', '  a.org', '    WATCH Project', '      ACTIVE Ship', '  c.org', '    ACTIVE Deliver' })
        end)
        local view = orgmode.agenda.views[1]
        vim.api.nvim_win_set_cursor(0, { view:get_lines()[#view:get_lines()].line_nr, 0 })
        orgmode.agenda:switch_to_item()
        assert.are.equal(vim.uv.fs_realpath(paths['c.org']), vim.uv.fs_realpath(vim.api.nvim_buf_get_name(0)))
        assert.are.equal(5, vim.fn.line('.'))
      end)
    end)

    it('filters custom headline properties in the TODO and Match views using ' .. source, function()
      helpers.create_agenda_files({
        {
          filename = 'tasks.org',
          content = {
            '#+CATEGORY: Work',
            '* TODO Plan',
            ':PROPERTIES:',
            ':OWNER: Alice',
            ':Points: 5',
            ':END:',
            '* TODO Review',
            ':PROPERTIES:',
            ':OWNER: Alice',
            ':Points: 2',
            ':END:',
            '* TODO Other',
            ':PROPERTIES:',
            ':OWNER: Bob',
            ':Points: 5',
            ':END:',
            '* TODO Unassigned',
          },
        },
      }, { org_todo_keywords = { 'TODO', '|', 'DONE' } })
      with_source(source, function()
        local agenda = orgmode.agenda
        for _, query in ipairs({
          'owner="Alice"+POINTS>=3',
          [[+OWNER~"^ali"+points~"^5$"+todo~"^todo$"]],
          [[todo="TODO"+points>=3-owner~"bob"]],
        }) do
          agenda:open_by_key('T'):wait()
          agenda.filters:parse(query)
          agenda:render()
          assert.are.same({ 'Work:', '  TODO Plan' }, outline(), query)

          agenda:tags({ match_query = query }):wait()
          assert.are.same({ 'Work:', '  TODO Plan' }, outline(), query)
        end
      end)
    end)

    it('matches any configured opportunity tag using ' .. source, function()
      helpers.create_agenda_files({
        {
          filename = 'ideas.org',
          content = {
            '#+CATEGORY: thought',
            '* Sketch :thought:',
            '** NEXT Explore :Chance:',
            '** Untagged',
            '* DONE Review :TREND:',
            '* Combined :chance:trend:',
            '* Other :afterthought:',
            '* Archived :thought:ARCHIVE:',
            '* Disabled :chance:',
            ':PROPERTIES:',
            ':DISABLE_TAG_FILTER: :chance:',
            ':END:',
            '* Prototype :idea:',
            '* Custom :lead:',
          },
        },
      }, {
        org_use_tag_inheritance = false,
        org_todo_keywords = { 'NEXT', '|', 'DONE' },
      })
      with_source(source, function()
        orgmode.agenda:open_by_key('O'):wait()
        assert.are.same({
          'thought:', '  Sketch', '    NEXT Explore', '  DONE Review', '  Combined', '  Prototype',
        }, outline())

        local opts = require('orgmode.config').opts
        helpers.with_var(opts, 'org_agenda_opportunity_tags', { 'LEAD' }, function()
          orgmode.agenda:open_by_key('O'):wait()
          assert.are.same({ 'thought:', '  Custom' }, outline())
        end)
        helpers.with_var(opts, 'org_agenda_opportunity_tags', {}, function()
          orgmode.agenda:open_by_key('O'):wait()
          assert.are.same({}, outline())
        end)
      end)
    end)

    it('shows opportunity files and filters existing entries by FILETAGS using ' .. source, function()
      local paths = helpers.create_agenda_files({
        {
          filename = 'notes.org',
          content = {
            '#+CATEGORY: Notes',
            '#+TITLE: Field notes',
            '#+FILETAGS: :IDEA:Research:',
            '* NEXT Explore :chance:urgent:',
            '* NEXT Read',
          },
        },
        {
          filename = 'empty.org',
          content = { '#+CATEGORY: Empty', '#+filetags: :thought:trend:' },
        },
        {
          filename = 'other.org',
          content = {
            '#+CATEGORY: Other',
            '#+FILETAGS: :idea:Private:',
            '#+DISABLE_FILETAGS_FILTER: :IDEA:',
            '* NEXT Other',
          },
        },
        {
          filename = 'hidden.org',
          content = { '#+CATEGORY: Hidden', '#+FILETAGS: :trend:', '#+DISABLE_FILETAGS_FILTER:', '* NEXT Hidden' },
        },
      }, {
        org_use_tag_inheritance = false,
        org_todo_keywords = { 'NEXT', '|', 'DONE' },
        org_agenda_sorting_strategy = { tags = { 'category-up' } },
      })
      with_source(source, function()
        orgmode.agenda:open_by_key('O'):wait()
        assert.are.same({
          'Empty:', '  [FILE] empty', 'Notes:', '  [FILE] Field notes', '    NEXT Explore',
        }, outline())
        local function filter(query, expected)
          orgmode.agenda.filters:parse(query)
          orgmode.agenda:render()
          assert.are.same(expected, outline(), query)
        end
        filter('research', { 'Notes:', '  [FILE] Field notes', '    NEXT Explore' })
        filter('research+urgent', { 'Notes:', '  NEXT Explore' })

        orgmode.agenda:open_by_key('n'):wait()
        local filters = orgmode.agenda.filters
        filters:parse_available_filters(orgmode.agenda.views)
        assert.are.same({ 'Research' }, filters:get_completion_list('res'))
        assert.are.same({}, filters:get_completion_list('tre'))
        filter('idea', { 'Notes:', '  NEXT Explore', '  NEXT Read' })
        filter([[tag~"^resear"+urgent]], { 'Notes:', '  NEXT Explore' })
        filter('private-idea', { 'Other:', '  NEXT Other' })

        orgmode.agenda:open_by_key('O'):wait()
        assert.is_true(vim.fn.search('Field notes', 'w') > 0)
        orgmode.agenda:switch_to_item()
        assert.are.equal(vim.uv.fs_realpath(paths['notes.org']), vim.uv.fs_realpath(vim.api.nvim_buf_get_name(0)))
        assert.are.equal(1, vim.fn.line('.'))
      end)
    end)

    it('sorts FILETAGS rows at the default priority alongside headlines using ' .. source, function()
      helpers.create_agenda_files({
        {
          filename = 'sorted.org',
          content = { '#+CATEGORY: Notes', '#+FILETAGS: :idea:warning:' },
        },
        {
          filename = 'priorities.org',
          content = {
            '#+CATEGORY: Tasks',
            '* [#C] Later :idea:warning:',
            ':PROPERTIES:',
            ':CATEGORY: Backlog',
            ':END:',
            '* [#A] First :idea:warning:',
          },
        },
      }, {
        org_use_tag_inheritance = false,
      })
      with_source(source, function()
        local sorting = require('orgmode.config').org_agenda_sorting_strategy
        local defaults = require('orgmode.config.defaults').org_agenda_sorting_strategy
        helpers.with_var(sorting, 'tags', defaults.tags, function()
          for _, key in ipairs({ 'O', 'W' }) do
            orgmode.agenda:open_by_key(key):wait()
            assert.are.same({
              'Tasks:', '  [#A] First', 'Notes:', '  [FILE] sorted', 'Backlog:', '  [#C] Later',
            }, outline())
          end
        end)
      end)
    end)

    it('keeps explicit headline tags when a file tag is disabled using ' .. source, function()
      helpers.create_agenda_files({
        {
          filename = 'disabled.org',
          content = {
            '#+CATEGORY: Work',
            '#+FILETAGS: :idea:Team:',
            '#+disable_filetags_filter: :idea:',
            '* NEXT Inherited',
            '* NEXT Explicit :idea:',
          },
        },
      }, {
        org_use_tag_inheritance = true,
        org_todo_keywords = { 'NEXT', '|', 'DONE' },
      })
      with_source(source, function()
        orgmode.agenda:open_by_key('O'):wait()
        assert.are.same({ 'Work:', '  NEXT Explicit' }, outline())
        orgmode.agenda:open_by_key('n'):wait()
        orgmode.agenda.filters:parse('team+idea')
        orgmode.agenda:render()
        assert.are.same({ 'Work:', '  NEXT Explicit' }, outline())
      end)
    end)

    it('matches file tags independently of inheritance in the calendar using ' .. source, function()
      local date = os.date('SCHEDULED: <%Y-%m-%d %a>')
      helpers.create_agenda_files({
        {
          filename = 'project.org',
          content = { '#+CATEGORY: Work', '#+FILETAGS: :idea:', '#+noinherit:', '* Plan :review:', date },
        },
        { filename = 'other.org', content = { '* Other :review:', date } },
      }, {
        org_use_tag_inheritance = true,
        org_agenda_span = 'day',
        ui = { input = { use_vim_ui = true } },
      })
      with_source(source, function()
        orgmode.agenda:open_by_key('O'):wait()
        assert.are.same({ 'Work:', '  [FILE] project' }, outline())
        orgmode.agenda:open_by_key('a'):wait()
        helpers.with_var(vim.ui, 'input', function(_, done)
          done('idea+review')
        end, function()
          orgmode.agenda:filter():wait()
        end)
        local titles = {}
        for _, line in ipairs(orgmode.agenda.views[1]:get_lines()) do
          if line.headline then
            table.insert(titles, (line.headline:get_title()))
          end
        end
        assert.are.same({ 'Plan' }, titles)
      end)
    end)

    it('cycles grouping without losing the filter or selected headline using ' .. source, function()
      local paths = helpers.create_agenda_files({
        {
          filename = 'home/index.org',
          content = {
            '#+CATEGORY: Plan', '#+FILETAGS: :idea:', '* NEXT Root :idea:', '** ACTIVE Child :idea:',
            ':PROPERTIES:', ':CATEGORY: Work', ':END:',
          },
        },
        { filename = 'home/work.org', content = { '#+CATEGORY: Work', '* NEXT Other :idea:', '* NEXT Hidden' } },
        { filename = 'lab/work.org', content = { '#+CATEGORY: Plan', '* NEXT More :idea:' } },
      }, {
        org_todo_keywords = { 'NEXT', 'ACTIVE', '|', 'DONE' },
        org_use_tag_inheritance = false,
        org_agenda_sorting_strategy = { todo = { 'category-up' }, tags = { 'category-keep' } },
      })
      with_source(source, function()
        local agenda = orgmode.agenda
        agenda:open_by_key('T'):wait()
        agenda.filters:parse('idea')
        agenda:render()
        local categories = outline()
        assert.is_true(vim.fn.search('ACTIVE Child', 'w') > 0)
        local function cycle(expected)
          vim.cmd('normal vg')
          assert.are.same(expected, outline())
          assert.are.equal('idea', agenda.filters.value)
          assert.are.equal('ACTIVE Child', vim.trim(vim.fn.getline('.')))
        end
        local directories = {
          'home/', '  NEXT Root', '    ACTIVE Child', '  work.org', '    NEXT Other',
          'lab/', '  work.org', '    NEXT More',
        }
        cycle(directories)
        assert.are.equal(2, vim.fn.foldlevel(4))
        agenda:redo('mapping'):wait()
        assert.are.same(directories, outline())
        assert.is_true(vim.fn.search('ACTIVE Child', 'w') > 0)
        cycle({ 'NEXT Root', 'ACTIVE Child', 'NEXT Other', 'NEXT More' })
        assert.are.equal(0, vim.fn.foldlevel(3))
        cycle(categories)
        assert.are.equal(1, vim.fn.foldlevel(2))

        agenda:open_by_key('O'):wait()
        assert.are.equal('category', agenda.views[1].grouping)
        vim.cmd('normal vg')
        assert.are.same(directories, outline())
        vim.cmd('normal vg')
        assert.are.same({ '[FILE] home/', 'NEXT Root', 'ACTIVE Child', 'NEXT Other', 'NEXT More' }, outline())
        vim.cmd('normal! 2G')
        local filename, row = agenda:_get_jump_target()
        assert.are.equal(vim.uv.fs_realpath(paths['home/index.org']), vim.uv.fs_realpath(filename))
        assert.are.equal(1, row)
        agenda:quit()
      end)
    end)

    it('groups inherited and path-derived categories across files using ' .. source, function()
      helpers.create_agenda_files({
        {
          filename = 'projects.org',
          content = {
            '#+CATEGORY: Projects', '* NEXT Alpha', '** NEXT Review',
            ':PROPERTIES:', ':CATEGORY: weekly', ':END:', '*** ACTIVE Prepare',
            '**** NEXT Report', ':PROPERTIES:', ':CATEGORY: Projects', ':END:',
          },
        },
        { filename = 'weekly_record/b.org', content = { '* NEXT Beta', '** ACTIVE Review' } },
        { filename = 'weekly_record/c.org', content = { '* ACTIVE Gamma' } },
      }, {
        org_todo_keywords = { 'NEXT', 'ACTIVE', '|', 'DONE' },
        org_agenda_sorting_strategy = { todo = { 'category-down' } },
      })
      with_source(source, function()
        orgmode.agenda:open_by_key('t'):wait()
        assert.are.same({
          'weekly:', '  projects.org', '    NEXT Review', '      ACTIVE Prepare',
          '  weekly_record/', '    b.org', '      NEXT Beta', '        ACTIVE Review', '    c.org', '      ACTIVE Gamma',
          'Projects:', '  NEXT Alpha', '    NEXT Report',
        }, outline())
      end)
    end)

    it('nests files beneath matching directory indexes using ' .. source, function()
      local function fixture(path, ...)
        return { filename = 'dir tree/' .. path, content = { '#+CATEGORY: Work', ... } }
      end
      local paths = helpers.create_agenda_files({
        fixture('index.org', '#+FILETAGS: :warning:', '* NEXT Overview :warning:', '** NEXT Milestone', '* NEXT Decisions'),
        fixture('a.org', '* NEXT Build'),
        fixture('dev/index.org', '#+TITLE: index.org', '#+FILETAGS: :warning:', '* NEXT Development :warning:'),
        fixture('dev/ticket.org', '* NEXT Fix', '** NEXT Verify'),
        fixture('devops/index.org', '* DONE Hidden'),
        fixture('devops/ticket.org', '* NEXT Deploy'),
        { filename = 'dir tree/dev/other.org', content = { '#+CATEGORY: Home', '* NEXT Rest' } },
      }, {
        org_todo_keywords = { 'NEXT', '|', 'DONE' },
        org_use_tag_inheritance = false,
        org_agenda_sorting_strategy = { todo = { 'category-up' } },
      })
      with_source(source, function()
        orgmode.agenda:open_by_key('W'):wait()
        assert.are.same({ 'Work:', '  NEXT Overview', '  [FILE] dev/', '    NEXT Development' }, outline())
        assert.is_true(vim.fn.search('^Work:$', 'w') > 0)
        orgmode.agenda:switch_to_item()
        assert.are.equal(vim.uv.fs_realpath(paths['dir tree/index.org']), vim.uv.fs_realpath(vim.api.nvim_buf_get_name(0)))
        assert.are.equal(1, vim.fn.line('.'))

        orgmode.agenda:open_by_key('n'):wait()
        assert.are.same({
          'Home:', '  NEXT Rest',
          'Work:', '  NEXT Overview', '    NEXT Milestone', '  NEXT Decisions',
          '  a.org', '    NEXT Build',
          '  dev/', '    NEXT Development', '    ticket.org', '      NEXT Fix', '        NEXT Verify',
          '  devops/', '    ticket.org', '      NEXT Deploy',
        }, outline())
        local row = vim.fn.search('^  dev/$', 'w')
        assert.is_true(row > 0)
        orgmode.agenda:switch_to_item()
        assert.are.equal(vim.uv.fs_realpath(paths['dir tree/dev/index.org']), vim.uv.fs_realpath(vim.api.nvim_buf_get_name(0)))
        assert.are.equal(1, vim.fn.line('.'))
      end)
    end)
  end

  it('keeps mixed states in the same tree after editing through a symlinked path', function()
    local path = vim.fn.tempname() .. '.org'
    local alias = vim.fn.tempname() .. '.org'
    vim.fn.writefile({ '#+CATEGORY: Tasks', '* NEXT Root', '** NEXT Child', '*** NEXT Grandchild' }, path)
    assert(vim.uv.fs_symlink(path, alias))
    orgmode.setup({ org_agenda_files = { alias }, org_todo_keywords = { 'NEXT', 'ACTIVE', '|', 'DONE' } })
    orgmode:init()
    orgmode.files:load():wait()
    orgmode.agenda:open_by_key('t'):wait()

    local function change_state(row, expected)
      vim.api.nvim_win_set_cursor(0, { row, 0 })
      orgmode.agenda:change_todo_state()
      assert.is_true(vim.wait(2000, function()
        return vim.deep_equal(expected, vim.api.nvim_buf_get_lines(0, 1, -1, false))
      end))
    end
    change_state(4, { 'Tasks:', '  NEXT Root', '    ACTIVE Child', '      NEXT Grandchild' })
    change_state(3, { 'Tasks:', '  ACTIVE Root', '    ACTIVE Child', '      NEXT Grandchild' })
  end)
end)
