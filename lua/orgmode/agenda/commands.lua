local function states(key, ...)
  local keywords = { ... }
  local label = table.concat(keywords, ', ')
  return { key = key, label = label, view = 'todo_filter', opts = { todo_keyword = keywords, header = label } }
end

return {
  { key = 'a', label = 'Agenda (calendar)', view = 'agenda' },
  states('n', 'NEXT'),
  states('A', 'NEXT', 'ACTIVE'),
  states('t', 'NEXT', 'ACTIVE', 'WATCH', 'SOMEDAY'),
  { key = 'T', label = 'Unfinished TODOs', view = 'todo', opts = { header = 'Unfinished TODOs' } },
  {
    key = 'L',
    label = 'All TODO states',
    view = 'todo_filter',
    opts = { todo_type = 'ALL', header = 'All TODO states' },
  },
  { key = 'W', label = 'WARNING', view = 'tags', opts = { match_query = 'warning|WARNING', header = 'WARNING' } },
  { key = 'O', label = 'Opportunities', view = 'opportunities' },
  { key = 'M', label = 'Match', view = 'tags' },
  { key = 'S', label = 'Search', view = 'search' },
}
