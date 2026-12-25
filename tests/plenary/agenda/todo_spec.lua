local orgmode = require('orgmode')
local helpers = require('tests.plenary.helpers')

local function outline()
  local view = orgmode.agenda.views[1]
  return vim.api.nvim_buf_get_lines(view.bufnr, view.subheader and 2 or 1, -1, false)
end

local function right_tags(pattern)
  local row = vim.fn.search(pattern, 'nw') - 1
  assert.is_true(row >= 0, pattern)
  local tags = {}
  for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(0, -1, { row, 0 }, { row, -1 }, { details = true })) do
    local details = mark[4]
    if details.virt_text_pos == 'right_align' then
      table.insert(tags, details.virt_text[1][1])
    end
  end
  return tags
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
    it('shows each date source once in task lists using ' .. source, function()
      helpers.create_agenda_files({
        {
          filename = 'dates.org',
          content = {
            '#+CATEGORY: Work',
            '* DONE Review :topic:',
            'CLOSED: [2026-02-27 Fri 09:56] SCHEDULED: <2026-02-25 Wed> DEADLINE: <2026-02-28 Sat>',
            '<2026-02-25 Wed 09:00> <2026-02-26 Thu 16:00>',
            '* DONE Plain',
            '[2026-02-25 Wed 16:00]',
          },
        },
      }, { org_todo_keywords = { 'TODO', '|', 'DONE' } })
      with_source(source, function()
        orgmode.agenda:open_by_key('L'):wait()
        for _ = 1, 3 do
          local row = vim.fn.search('D Review → ! ○ ✓$', 'nw')
          assert.is_true(row > 0)
          local line = orgmode.agenda.views[1]:get_line(row)
          local marked = {}
          for _, token in ipairs(line.tokens) do
            if token.hl_group == '@org.agenda.deadline.marker' then
              table.insert(marked, token.content)
            end
          end
          assert.are.same({ '!' }, marked)
          assert.is_true(vim.fn.search('D Plain$', 'nw') > 0)
          vim.cmd('normal vg')
        end
        vim.cmd('normal vt')
        assert.are.same({ ':topic:' }, right_tags('Review → ! ○ ✓$'))
      end)
    end)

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
        assert.are.same({ 'a', 'n', 'A', 't', 'T', 'L', 'W', 'O', 'M', 'S' }, keys)

        orgmode.agenda:open_by_key('a'):wait()
        local calendar = orgmode.agenda.views[1]:get_lines()
        assert.matches('^Day%-agenda', calendar[1]:compile().content)
        assert.is_true(calendar[2].metadata.agenda_day:is_today())
        local dated_titles = {}
        for _, line in ipairs(calendar) do
          if line.headline then
            table.insert(dated_titles, (line.headline:get_title()))
            assert.matches('N Other$', line:compile().content)
          end
        end
        assert.are.same({ 'Other' }, dated_titles)

        local function check(key, expected)
          orgmode.agenda:open_by_key(key):wait()
          assert.are.same(expected, outline(), key)
        end
        check('n', {
          'Tasks:', '├─ N Plan', '├─ N Other →', '└─ N Review', 'Remote:', '└─ N Remote task',
        })
        check('A', {
          'Tasks:', '├─ N Plan', '│  └─ A Ship', '├─ N Other →', '├─ N Review', '│  └─ A Deliver',
          '└─ A Independent', 'Remote:', '└─ N Remote task',
        })
        check('t', {
          'Tasks:', '├─ N Other →', '├─ N Review', '│  └─ A Deliver', '├─ A Independent', '└─ W Project',
          '   ├─ N Plan', '   │  └─ A Ship', '   └─ S Later', 'Remote:', '└─ N Remote task',
        })
        orgmode.agenda.filters:parse([[/Project\|Ship/]])
        orgmode.agenda:render()
        assert.are.same({ 'Tasks:', '└─ W Project', '   └─ A Ship' }, outline())
        check('T', {
          'Tasks:', '├─ N Other →', '├─ N Review', '│  └─ A Deliver', '├─ A Independent', '├─ W Project',
          '│  ├─ T Hidden bridge', '│  │  └─ N Plan', '│  │     └─ A Ship',
          '│  └─ S Later', '└─ W Approval', 'Remote:', '└─ N Remote task',
        })
        local tag_matches = {
          'Tasks:', '├─ N Review', '│  └─ A Deliver', '├─ W Project', '│  └─ N Plan', '│     └─ A Ship',
          '├─ D Finished', '└─ [FILE] c.org', 'Remote:', '├─ N Remote task', '└─ [FILE] b.org',
        }
        local warnings = vim.deepcopy(tag_matches)
        table.insert(warnings, 4, '├─ A Independent')
        check('W', warnings)
        check('x', tag_matches)

        local query = 'warning'
        helpers.with_var(vim.ui, 'input', function(_, done)
          done(query)
        end, function()
          check('M', tag_matches)
          query = 'needle'
          check('S', { 'Tasks:', '├─ A Deliver', '└─ W Project', '   └─ A Ship' })
        end)
        assert.is_true(vim.fn.search('A Deliver$', 'w') > 0)
        orgmode.agenda:switch_to_item()
        assert.are.equal(vim.uv.fs_realpath(paths['c.org']), vim.uv.fs_realpath(vim.api.nvim_buf_get_name(0)))
        assert.are.equal(5, vim.fn.line('.'))
      end)
    end)

    it('lists every configured state, skipping plain and archived headlines using ' .. source, function()
      helpers.create_agenda_files({
        {
          filename = 'states.org',
          content = {
            '#+CATEGORY: Work', '#+FILETAGS: :idea:',
            '* Notes',
            '** DONE Shipped',
            '*** NEXT Follow up',
            '* CANCELLED Dropped',
            '* REVIEW Proposal',
            '* NEXT Archived :ARCHIVE:',
            '* DONE Archived too :ARCHIVE:',
          },
        },
      }, { org_todo_keywords = { 'NEXT', 'REVIEW', '|', 'DONE', 'CANCELLED' } })
      with_source(source, function()
        local agenda = orgmode.agenda
        agenda:open_by_key('T'):wait()
        assert.are.same({ 'Work:', '├─ N Follow up', '└─ R Proposal' }, outline())
        agenda:open_by_key('L'):wait()
        assert.are.same({
          'Work:', '├─ R Proposal', '├─ D Shipped', '│  └─ N Follow up', '└─ C Dropped',
        }, outline())
        agenda:cycle_grouping()
        agenda:cycle_grouping()
        assert.are.same({ 'N Follow up', 'R Proposal', 'D Shipped', 'C Dropped' }, outline())
        agenda.filters:parse('todo="DONE"')
        agenda:render()
        assert.are.same({ 'D Shipped' }, outline())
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
          assert.are.same({ 'Work:', '└─ T Plan' }, outline(), query)

          agenda:tags({ match_query = query }):wait()
          assert.are.same({ 'Work:', '└─ T Plan' }, outline(), query)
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
          'thought:', '├─ D Review', '├─ Sketch', '│  └─ N Explore', '├─ Combined', '└─ Prototype',
        }, outline())

        local opts = require('orgmode.config').opts
        helpers.with_var(opts, 'org_agenda_opportunity_tags', { 'LEAD' }, function()
          orgmode.agenda:open_by_key('O'):wait()
          assert.are.same({ 'thought:', '└─ Custom' }, outline())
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
          'Empty:', '└─ [FILE] empty.org', 'Notes:', '├─ N Explore', '└─ [FILE] notes.org',
        }, outline())
        assert.are.same({}, right_tags('notes\\.org$'))
        assert.are.same({}, right_tags('N Explore$'))
        local function filter(query, expected)
          orgmode.agenda.filters:parse(query)
          orgmode.agenda:render()
          assert.are.same(expected, outline(), query)
        end
        filter('research', { 'Notes:', '├─ N Explore', '└─ [FILE] notes.org' })
        filter('research+urgent', { 'Notes:', '└─ N Explore' })

        orgmode.agenda:open_by_key('n'):wait()
        local filters = orgmode.agenda.filters
        filters:parse_available_filters(orgmode.agenda.views)
        assert.are.same({ 'Research' }, filters:get_completion_list('res'))
        assert.are.same({}, filters:get_completion_list('tre'))
        filter('idea', { 'Notes:', '├─ N Explore', '└─ N Read' })
        assert.are.same({}, right_tags('N Read$'))
        filter([[tag~"^resear"+urgent]], { 'Notes:', '└─ N Explore' })
        filter('private-idea', { 'Other:', '└─ N Other' })

        orgmode.agenda:open_by_key('O'):wait()
        assert.is_true(vim.fn.search('notes\\.org$', 'w') > 0)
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
              'Tasks:', '└─ [#A] First', 'Notes:', '└─ [FILE] sorted.org', 'Backlog:', '└─ [#C] Later',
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
        assert.are.same({ 'Work:', '└─ N Explicit' }, outline())
        assert.are.same({}, right_tags('N Explicit$'))
        orgmode.agenda:open_by_key('n'):wait()
        orgmode.agenda.filters:parse('team+idea')
        orgmode.agenda:render()
        assert.are.same({ 'Work:', '└─ N Explicit' }, outline())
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
        assert.are.same({ 'Work:', '└─ [FILE] project.org' }, outline())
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
        assert.are.same({}, right_tags('Plan$'))
        assert.is_true(vim.fn.search('Plan$', 'w') > 0)
        local cursor = vim.api.nvim_win_get_cursor(0)
        vim.cmd('normal vt')
        assert.are.same({ ':idea:review:' }, right_tags('Plan$'))
        assert.are.same(cursor, vim.api.nvim_win_get_cursor(0))
        assert.are.equal('idea+review', orgmode.agenda.filters.value)
        vim.cmd('normal vt')
        assert.are.same({}, right_tags('Plan$'))
        helpers.with_var(require('orgmode.config').opts, 'org_agenda_remove_tags', false, function()
          orgmode.agenda:open_by_key('a'):wait()
          assert.are.same({ ':idea:review:' }, right_tags('Plan$'))
        end)
      end)
    end)

    it('toggles tags for the current list while preserving folds and grouping using ' .. source, function()
      helpers.create_agenda_files({
        {
          filename = 'project/index.org',
          content = { '#+FILETAGS: :team:', '* NEXT Plan :urgent:', '** NEXT Review :docs:' },
        },
      }, { org_todo_keywords = { 'NEXT', '|', 'DONE' }, org_use_tag_inheritance = false })
      with_source(source, function()
        local agenda = orgmode.agenda
        agenda:open_by_key('T'):wait()
        agenda.filters:parse('team')
        agenda:render()
        vim.cmd('normal vg')
        assert.are.same({}, right_tags('N Plan$'))
        assert.is_true(vim.fn.search('N Plan$', 'w') > 0)
        vim.cmd('normal! za')
        local cursor = vim.api.nvim_win_get_cursor(0)
        vim.cmd('normal vt')
        assert.are.same(cursor, vim.api.nvim_win_get_cursor(0))
        assert.are.equal(cursor[1], vim.fn.foldclosed(cursor[1] + 1))
        assert.are.equal('directory', agenda.views[1].grouping)
        assert.are.equal('team', agenda.filters.value)
        assert.are.same({ ':team:' }, right_tags('^project/$'))
        assert.are.same({ ':team:urgent:' }, right_tags('N Plan$'))
        vim.cmd('normal vg')
        assert.are.same({ ':team:docs:' }, right_tags('N Review$'))
        vim.cmd('normal vt')
        assert.are.same({}, right_tags('N Review$'))
        vim.cmd('normal vt')
        agenda:open_by_key('T'):wait()
        assert.are.same({}, right_tags('N Plan$'))
      end)
    end)

    it('hides tags by default and allows a custom list to show them using ' .. source, function()
      helpers.create_agenda_files({
        {
          filename = 'work/index.org',
          content = { '#+CATEGORY: Work', '#+FILETAGS: :team:', '* NEXT Overview' },
        },
        {
          filename = 'work/plan.org',
          content = { '#+CATEGORY: Work', '#+FILETAGS: :work:team:', '* NEXT Plan :team:urgent:' },
        },
      }, {
        org_use_tag_inheritance = false,
        org_todo_keywords = { 'NEXT', '|', 'DONE' },
        org_agenda_custom_commands = {
          v = { types = { { type = 'tags', match = 'todo="NEXT"', org_agenda_remove_tags = false } } },
        },
      })
      with_source(source, function()
        orgmode.agenda:open_by_key('n'):wait()
        orgmode.agenda:cycle_grouping()
        assert.are.same({}, right_tags('^Work/$'))
        assert.are.same({}, right_tags('plan\\.org$'))
        assert.are.same({}, right_tags('N Plan$'))
        orgmode.agenda:open_by_key('v'):wait()
        assert.are.same({ ':work:team:urgent:' }, right_tags('N Plan$'))
        orgmode.agenda:cycle_grouping()
        assert.are.same({ ':team:' }, right_tags('^Work/$'))
        assert.are.same({ ':work:team:' }, right_tags('plan\\.org$'))
        assert.are.same({ ':work:team:urgent:' }, right_tags('N Plan$'))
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
        local categories = {
          'Plan:', '├─ N Root', '└─ N More', 'Work:', '├─ N Other', '└─ A Child',
        }
        assert.are.same(categories, outline())
        assert.is_true(vim.fn.search('A Child', 'w') > 0)
        local function cycle(expected)
          vim.cmd('normal vg')
          assert.are.same(expected, outline())
          assert.are.equal('idea', agenda.filters.value)
          assert.matches('A Child$', vim.fn.getline('.'))
        end
        local directories = {
          'Plan/', '├─ N Root', '│  └─ A Child', '└─ Work', '   └─ N Other',
          'lab/', '└─ Plan', '   └─ N More',
        }
        cycle(directories)
        assert.are.equal(2, vim.fn.foldlevel(4))
        agenda:redo('mapping'):wait()
        assert.are.same(directories, outline())
        assert.is_true(vim.fn.search('A Child', 'w') > 0)
        cycle({ 'N Root', 'N Other', 'N More', 'A Child' })
        assert.are.equal(0, vim.fn.foldlevel(3))
        cycle(categories)
        assert.are.equal(1, vim.fn.foldlevel(2))

        agenda:open_by_key('O'):wait()
        assert.are.equal('category', agenda.views[1].grouping)
        vim.cmd('normal vg')
        assert.are.same(directories, outline())
        vim.cmd('normal vg')
        assert.are.same({ 'N Root', 'N Other', 'N More', 'A Child', '[FILE] Plan' }, outline())
        vim.cmd('normal! G')
        local filename, row = agenda:_get_jump_target()
        assert.are.equal(vim.uv.fs_realpath(paths['home/index.org']), vim.uv.fs_realpath(filename))
        assert.are.equal(1, row)
        agenda:quit()
      end)
    end)

    it('sorts each branch and flat lists by configured state before priority using ' .. source, function()
      helpers.create_agenda_files({
        {
          filename = 'work/index.org',
          content = {
            '#+CATEGORY: Work',
            '* ACTIVE [#A] Parent',
            '** ACTIVE Last',
            '** NEXT [#C] Later',
            '** NEXT [#A] Urgent',
            '* SOMEDAY [#C] Someday',
            '* NEXT [#A] Earlier',
          },
        },
        { filename = 'work/plan.org', content = { '#+CATEGORY: Work', '* NEXT Plan' } },
      }, {
        org_todo_keywords = { 'SOMEDAY', 'NEXT', 'ACTIVE', '|', 'DONE' },
        org_agenda_sorting_strategy = { todo = { 'priority-down' } },
      })
      with_source(source, function()
        local agenda = orgmode.agenda
        agenda:open_by_key('T'):wait()
        local directory = {
          'Work/', '├─ S [#C] Someday', '├─ N [#A] Earlier', '├─ A [#A] Parent',
          '│  ├─ N [#A] Urgent', '│  ├─ N [#C] Later', '│  └─ A Last',
          '└─ plan.org', '   └─ N Plan',
        }
        local category = {
          'Work:', '├─ S [#C] Someday', '├─ N [#A] Earlier', '├─ N Plan', '└─ A [#A] Parent',
          '   ├─ N [#A] Urgent', '   ├─ N [#C] Later', '   └─ A Last',
        }
        assert.are.same(category, outline())
        agenda:cycle_grouping()
        assert.are.same(directory, outline())
        agenda:cycle_grouping()
        local flat = {
          'S [#C] Someday', 'N [#A] Urgent', 'N [#A] Earlier', 'N Plan', 'N [#C] Later', 'A [#A] Parent', 'A Last',
        }
        assert.are.same(flat, outline())
        agenda:redo('mapping'):wait()
        assert.are.same(flat, outline())
        agenda:cycle_grouping()
        assert.are.same(category, outline())
      end)
    end)

    it('separates display names from inherited and path-derived filter values using ' .. source, function()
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
          'weekly:', '└─ N Review', '   └─ A Prepare',
          'Projects:', '└─ N Alpha', '   └─ N Report',
          'c.org:', '└─ A Gamma', 'b.org:', '└─ N Beta', '   └─ A Review',
        }, outline())
        orgmode.agenda.filters:parse('category="weekly"')
        orgmode.agenda:render()
        assert.are.same({
          'weekly:', '└─ N Review', '   └─ A Prepare',
          'c.org:', '└─ A Gamma', 'b.org:', '└─ N Beta', '   └─ A Review',
        }, outline())
      end)
    end)

    it('uses the same source names across layouts and preserves category filters using ' .. source, function()
      helpers.create_agenda_files({
        { filename = 'lab/index.org', content = { '#+TITLE: Long page title', '* NEXT Start' } },
        { filename = 'lab/notes.org', content = {
          '#+TITLE: Work in progress', '#+FILETAGS: :idea:', '* NEXT Read :idea:',
        } },
        { filename = 'lab/spec.org', content = {
          '#+CATEGORY: Network', '#+FILETAGS: :idea:', '* NEXT Design :idea:',
        } },
      }, {
        org_todo_keywords = { 'NEXT', '|', 'DONE' },
        org_agenda_sorting_strategy = { todo = { 'category-keep' }, tags = { 'category-keep' } },
      })
      with_source(source, function()
        local agenda = orgmode.agenda
        agenda:open_by_key('n'):wait()
        assert.are.same({
          'lab:', '└─ N Start', 'notes.org:', '└─ N Read', 'Network:', '└─ N Design',
        }, outline())
        agenda.filters:parse('category="lab/notes"')
        agenda:render()
        assert.are.same({ 'notes.org:', '└─ N Read' }, outline())
        agenda:open_by_key('O'):wait()
        agenda:cycle_grouping()
        assert.are.same({
          'lab/', '├─ [FILE] notes.org', '│  └─ N Read', '└─ [FILE] Network', '   └─ N Design',
        }, outline())
        agenda:cycle_grouping()
        assert.are.same({ 'N Read', 'N Design', '[FILE] notes.org', '[FILE] Network' }, outline())
      end)
    end)

    it('keeps files with equal fallback names separate and merges explicit categories using ' .. source, function()
      helpers.create_agenda_files({
        { filename = 'one/dev.org', content = {
          '* ACTIVE One', '** NEXT Child', '** NEXT Shared', ':PROPERTIES:', ':CATEGORY: Build', ':END:',
        } },
        { filename = 'two/dev.org', content = {
          '* NEXT Two', '** ACTIVE Also shared', ':PROPERTIES:', ':CATEGORY: BUILD', ':END:',
        } },
      }, {
        org_todo_keywords = { 'NEXT', 'ACTIVE', '|', 'DONE' },
        org_agenda_sorting_strategy = { todo = { 'category-keep' } },
      })
      with_source(source, function()
        orgmode.agenda:open_by_key('T'):wait()
        assert.are.same({
          'dev.org:', '└─ A One', '   └─ N Child',
          'Build:', '├─ N Shared', '└─ A Also shared',
          'dev.org:', '└─ N Two',
        }, outline())
      end)
    end)

    it('names directories from explicit index categories even after filtering using ' .. source, function()
      local paths = helpers.create_agenda_files({
        { filename = 'project/index.org', content = {
          '#+category: CMU400', '* NEXT Read', ':PROPERTIES:', ':CATEGORY: Override', ':END:',
        } },
        { filename = 'project/a/index.org', content = { '#+CATEGORY: Network', '* DONE Old' } },
        { filename = 'project/a/plan.org', content = { '* NEXT Build :keep:' } },
        { filename = 'project/b/index.org', content = { '#+CATEGORY: Network', '* NEXT Test :keep:' } },
        { filename = 'project/c/index.org', content = { '#+TITLE: Notes', '* NEXT Check :keep:' } },
        { filename = 'project/sim.org', content = { '#+CATEGORY: Other', '* NEXT Simulate :keep:' } },
      }, {
        org_todo_keywords = { 'NEXT', '|', 'DONE' },
        org_agenda_sorting_strategy = { todo = { 'category-keep' } },
      })
      with_source(source, function()
        local agenda = orgmode.agenda
        agenda:open_by_key('n'):wait()
        agenda:cycle_grouping()
        local expected = {
          'CMU400/', '├─ N Read',
          '├─ Network/', '│  └─ plan.org', '│     └─ N Build',
          '├─ Network/', '│  └─ N Test',
          '├─ c/', '│  └─ N Check',
          '└─ Other', '   └─ N Simulate',
        }
        assert.are.same(expected, outline())
        agenda.filters:parse('keep')
        agenda:render()
        table.remove(expected, 2)
        assert.are.same(expected, outline())
        vim.api.nvim_win_set_cursor(0, { 2, 0 })
        local filename, row = agenda:_get_jump_target()
        assert.are.equal(vim.uv.fs_realpath(paths['project/index.org']), vim.uv.fs_realpath(filename))
        assert.are.equal(1, row)
      end)
    end)

    it('nests files beneath matching directory indexes using ' .. source, function()
      local function fixture(path, ...)
        return { filename = 'dir tree/' .. path, content = { '#+CATEGORY: Work', ... } }
      end
      local paths = helpers.create_agenda_files({
        fixture('a.org', '* NEXT Build'),
        fixture('dev/index.org', '#+TITLE: index.org', '#+FILETAGS: :warning:', '* NEXT Development :warning:'),
        { filename = 'dir tree/dev/other.org', content = { '#+CATEGORY: Home', '* NEXT Rest' } },
        fixture('dev/ticket.org', '* NEXT Fix', '** NEXT Verify'),
        fixture('devops/index.org', '* DONE Hidden'),
        fixture('devops/ticket.org', '* NEXT Deploy'),
        fixture('index.org', '#+FILETAGS: :warning:', '* NEXT Overview :warning:', '** NEXT Milestone', '* NEXT Decisions'),
      }, {
        org_todo_keywords = { 'NEXT', '|', 'DONE' },
        org_use_tag_inheritance = false,
        org_agenda_sorting_strategy = { todo = { 'category-up' } },
      })
      with_source(source, function()
        orgmode.agenda:open_by_key('W'):wait()
        assert.are.same({
          'Work:', '├─ N Development', '├─ N Overview', '├─ [FILE] dev', '└─ [FILE] dir tree',
        }, outline())
        orgmode.agenda:cycle_grouping()
        assert.are.same({ 'Work/', '├─ N Overview', '└─ [FILE] dev/', '   └─ N Development' }, outline())
        assert.is_true(vim.fn.search('^Work/$', 'w') > 0)
        orgmode.agenda:switch_to_item()
        assert.are.equal(vim.uv.fs_realpath(paths['dir tree/index.org']), vim.uv.fs_realpath(vim.api.nvim_buf_get_name(0)))
        assert.are.equal(1, vim.fn.line('.'))

        orgmode.agenda:open_by_key('n'):wait()
        assert.are.same({
          'Home:', '└─ N Rest', 'Work:', '├─ N Build', '├─ N Development', '├─ N Fix', '│  └─ N Verify',
          '├─ N Deploy', '├─ N Overview', '│  └─ N Milestone', '└─ N Decisions',
        }, outline())
        orgmode.agenda:cycle_grouping()
        assert.are.same({
          'Work/', '├─ N Overview', '│  └─ N Milestone', '├─ N Decisions',
          '├─ a.org', '│  └─ N Build',
          '├─ dev/', '│  ├─ N Development', '│  ├─ Home', '│  │  └─ N Rest',
          '│  └─ Work', '│     └─ N Fix', '│        └─ N Verify',
          '└─ devops/', '   └─ Work', '      └─ N Deploy',
        }, outline())
        local row = vim.fn.search('^├─ dev/$', 'w')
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
    change_state(4, { 'Tasks:', '└─ N Root', '   └─ A Child', '      └─ N Grandchild' })
    change_state(3, { 'Tasks:', '└─ A Root', '   └─ A Child', '      └─ N Grandchild' })
  end)
end)
