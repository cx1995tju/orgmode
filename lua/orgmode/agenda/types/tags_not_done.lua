local OrgAgendaTagsType = require('orgmode.agenda.types.tags')

---@class OrgAgendaTagsNotDoneType:OrgAgendaTagsType
local OrgAgendaTagsNotDoneType = {}
OrgAgendaTagsNotDoneType.__index = OrgAgendaTagsNotDoneType

---@param opts OrgAgendaTagsTypeOpts
function OrgAgendaTagsNotDoneType:new(opts)
  setmetatable(self, { __index = OrgAgendaTagsType })
  local obj = OrgAgendaTagsType:new(opts)
  if not obj then
    return nil
  end
  setmetatable(obj, self)
  return obj
end

function OrgAgendaTagsNotDoneType:get_file_headlines(file)
  local headlines = OrgAgendaTagsType.get_file_headlines(self, file)
  return vim.tbl_filter(function(headline)
    local _, _, type = headline:get_todo()
    -- Exclude DONE and CANCELLED, keep everything else (including no TODO keyword)
    return type ~= 'DONE' and type ~= 'CANCELLED'
  end, headlines)
end

function OrgAgendaTagsNotDoneType:_get_header()
  if self.header then
    return self.header
  end
  return 'Headlines with TAGS match (excl. DONE/CANCELLED): ' .. (self.match_query or '')
end

return OrgAgendaTagsNotDoneType
