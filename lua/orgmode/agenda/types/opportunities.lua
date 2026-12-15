local config = require('orgmode.config')
local TodoFilter = require('orgmode.agenda.types.todo_filter')

local Opportunities = setmetatable({}, { __index = TodoFilter })
Opportunities.__index = Opportunities

---@param opts OrgAgendaTodoFilterOpts
function Opportunities:new(opts)
  opts.header = opts.header or 'Opportunities'
  opts.sorting_strategy = opts.sorting_strategy or config.org_agenda_sorting_strategy.tags
  local view = TodoFilter.new(self, opts)
  view.tags = {}
  for _, tag in ipairs(config.org_agenda_opportunity_tags) do
    view.tags[vim.fn.tolower(tag)] = true
  end
  return view
end

---@param headline OrgHeadline|OrgIndexedHeadline
function Opportunities:_headline_matches_type_filter(headline)
  for _, tag in ipairs(headline:get_tags()) do
    if self.tags[vim.fn.tolower(tag)] and not headline:should_filter_tags({ tag }) then
      return true
    end
  end
  return false
end

return Opportunities
