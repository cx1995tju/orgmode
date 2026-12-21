local OrgAgendaTodosType = require('orgmode.agenda.types.todo')

---@class OrgAgendaTodoFilterOpts:OrgAgendaTodosTypeOpts
---@field todo_keyword? string|string[]  exact todo keyword(s) to match
---@field todo_type? 'DONE'|'TODO'|'ALL'  match by todo type category
---@field exclude_categories? string[]  exclude headlines whose category contains any of these (case-insensitive)
---@field filter_header? string  header text for the agenda view

local OrgAgendaTodoFilterType = setmetatable({}, { __index = OrgAgendaTodosType })
OrgAgendaTodoFilterType.__index = OrgAgendaTodoFilterType

---@param opts OrgAgendaTodoFilterOpts
function OrgAgendaTodoFilterType:new(opts)
  opts = opts or {}
  local this = OrgAgendaTodosType.new(self, opts)
  this._todo_keyword = opts.todo_keyword
  this._todo_type = opts.todo_type
  this._exclude_categories = opts.exclude_categories
  this._filter_header = opts.filter_header
  this.todo_only = opts.todo_only == nil and false or opts.todo_only
  return setmetatable(this, self)
end

function OrgAgendaTodoFilterType:get_file_headlines(file)
  return vim.tbl_filter(function(headline)
    return not headline:is_archived() and self:_headline_matches_type_filter(headline)
  end, file:get_headlines())
end

function OrgAgendaTodoFilterType:_headline_matches_type_filter(headline)
  if not self:_match_todo(headline) then
    return false
  end
  if not self:_match_exclude_category(headline) then
    return false
  end
  return true
end

function OrgAgendaTodoFilterType:_get_header()
  if self.header then
    return self.header
  end
  if self._filter_header then
    return self._filter_header
  end
  return 'Filtered TODO items'
end

---@private
function OrgAgendaTodoFilterType:_match_todo(headline)
  if self._todo_keyword then
    local keywords = type(self._todo_keyword) == 'table' and self._todo_keyword or { self._todo_keyword }
    local todo = headline:get_todo()
    for _, kw in ipairs(keywords) do
      if todo == kw then
        return true
      end
    end
    return false
  end
  if self._todo_type == 'DONE' then
    return headline:is_done()
  elseif self._todo_type == 'TODO' then
    return headline:is_todo()
  elseif self._todo_type == 'ALL' then
    return headline:is_todo() or headline:is_done()
  end
  return true
end

---@private
function OrgAgendaTodoFilterType:_match_exclude_category(headline)
  if not self._exclude_categories then
    return true
  end
  local category = headline:get_category():lower()
  for _, excl in ipairs(self._exclude_categories) do
    if category:find(excl:lower()) then
      return false
    end
  end
  return true
end

return OrgAgendaTodoFilterType
