local M = {}

-- Clock intervals are the only calendar entries with a blank source column.
M.source = { Clock = '', Closed = '✓', Plan = '→', Due = '!', Event = '○' }
M.highlights = { Due = '@org.agenda.deadline.marker' }

function M.width()
  local width = 1
  for _, mark in pairs(M.source) do
    width = math.max(width, vim.api.nvim_strwidth(mark))
  end
  return width
end

function M.initial(keyword)
  return vim.fn.strcharpart(keyword, 0, 1)
end

-- List views show one headline even when it has several dates or repeats.
function M.for_headline(headline)
  local present = {}
  for _, date in ipairs(headline:get_valid_dates_for_agenda()) do
    if date:is_scheduled() then
      present.Plan = true
    elseif date:is_deadline() then
      present.Due = true
    elseif date:is_none() then
      present.Event = true
    end
  end
  present.Closed = headline:get_closed_date() ~= nil
  local kinds = {}
  for _, kind in ipairs({ 'Plan', 'Due', 'Event', 'Closed' }) do
    if present[kind] then
      table.insert(kinds, kind)
    end
  end
  return kinds
end

return M
