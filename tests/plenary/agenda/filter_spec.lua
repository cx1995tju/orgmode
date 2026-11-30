local AgendaFilter = require('orgmode.agenda.filter')
local helpers = require('tests.plenary.helpers')

describe('Agenda filter', function()
  it('matches a bare name against either the category or a tag', function()
    local file = helpers.create_file({
      '#+CATEGORY: Work',
      '* Review plan :urgent:',
      '* Read notes :Work:',
      ':PROPERTIES:',
      ':CATEGORY: Personal',
      ':END:',
      '* Other task',
      ':PROPERTIES:',
      ':CATEGORY: Workshop',
      ':END:',
    })
    local by_category, by_tag, other = unpack(file:get_headlines())
    local filter = AgendaFilter:new()
    filter:parse('Work')
    assert.is_true(filter:matches(by_category))
    assert.is_true(filter:matches(by_tag))
    assert.is_false(filter:matches(other))

    filter:parse('-Work')
    assert.is_false(filter:matches(by_category))
    assert.is_false(filter:matches(by_tag))
    assert.is_true(filter:matches(other))

    filter:parse('+Work+urgent/plan/')
    assert.is_true(filter:matches(by_category))
    assert.is_false(filter:matches(by_tag))
    filter:parse('category="Work"')
    assert.is_true(filter:matches(by_category))
    assert.is_false(filter:matches(by_tag))

    assert.is_false(AgendaFilter:new({ types = { 'tags' } }):parse('Work'):matches(by_category))
    assert.is_false(AgendaFilter:new({ types = { 'categories' } }):parse('Work'):matches(by_tag))
  end)

  it('recognizes a complete category containing filter delimiters', function()
    local file = helpers.create_file({
      '#+CATEGORY: team/next-release',
      '* Review plan version=2 :urgent:',
      '* Another plan',
      ':PROPERTIES:',
      ':CATEGORY: team',
      ':END:',
    })
    local release, team = unpack(file:get_headlines())
    local filter = AgendaFilter:new()
    filter:parse_available_filters({
      {
        get_lines = function()
          return { { headline = release }, { headline = team } }
        end,
      },
    })
    for _, expression in ipairs({
      'team/next-release',
      'urgent+team/next-release/plan/',
      '/plan/+team/next-release',
      'team/next-release/version=2/',
      'category="team/next-release"',
    }) do
      filter:parse(expression)
      assert.is_true(filter:matches(release), expression)
      assert.is_false(filter:matches(team), expression)
    end
    filter:parse('team/plan/')
    assert.is_true(filter:matches(team))
    assert.is_false(filter:matches(release))
  end)
end)
