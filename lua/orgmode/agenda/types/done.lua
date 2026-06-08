local OrgAgendaTodosType = require('orgmode.agenda.types.todo') -- 确保路径正确

-- 1. 继承原有的 TodosType
local OrgAgendaDoneType = setmetatable({}, { __index = OrgAgendaTodosType })
OrgAgendaDoneType.__index = OrgAgendaDoneType

function OrgAgendaDoneType:new(opts)
  -- 调用父类构造函数
  local this = OrgAgendaTodosType.new(self, opts)
  -- 关键点：关闭只显示未完成任务的开关
  this.todo_only = false
  return setmetatable(this, self)
end

-- 2. 覆盖：返回状态为 DONE 的任务(weekly, daily 中的除外)
function OrgAgendaDoneType:get_file_headlines(file)
  return vim.tbl_filter(function(headline)
    local category = headline:get_category():lower()
    if headline:is_done() then
	    if not category:find('weekly') and not category:find('daily') then
		    return true
	    end
    end
    return false
  end, file:get_headlines())
end

function OrgAgendaDoneType:_headline_matches_type_filter(headline)
  if not headline:is_done() then
    return false
  end
  local category = headline:get_category():lower()
  return not category:find('weekly') and not category:find('daily')
end

-- 3. 覆盖：更新 Header 描述
function OrgAgendaDoneType:_get_header()
  if self.header then return self.header end
  return 'Global list of DONE items (exclude: weekly, daily)'
end

return OrgAgendaDoneType
