local OrgLinkUrl = require('orgmode.org.links.url')
local Range = require('orgmode.files.elements.range')
local ts_utils = require('orgmode.utils.treesitter')

---@class OrgHyperlink
---@field url OrgLinkUrl
---@field desc string | nil
---@field range? OrgRange
local OrgHyperlink = {}

---@param str string
---@param range? OrgRange
---@return OrgHyperlink
function OrgHyperlink:new(str, range)
  local this = setmetatable({}, { __index = OrgHyperlink })
  local parts = vim.split(str, '][', { plain = true })
  this.url = OrgLinkUrl:new(parts[1] or '')
  this.desc = parts[2]
  this.range = range
  return this
end

---Indexed agenda rows have no link extmarks. Inspect just the displayed line.
---@return OrgHyperlink | nil
function OrgHyperlink.from_line_at_cursor()
  local line = vim.api.nvim_get_current_line()
  if not line:find('[[', 1, true) then
    return nil
  end
  local row, col = unpack(vim.api.nvim_win_get_cursor(0))
  -- Adjacent links and priority cookies in descriptions can be parsed as
  -- ordinary text. Match the brackets using byte offsets, like the cursor.
  for first, body, after in line:gmatch('()%[%[([^%]].-)%]%]()') do
    if first <= col + 1 and col + 1 < after then
      return OrgHyperlink:new(body, Range:new({
        start_line = row,
        end_line = row,
        start_col = first,
        end_col = after - 1,
      }))
    end
  end
end

---@param node TSNode
---@param source number | string
---@return OrgHyperlink
function OrgHyperlink.from_node(node, source)
  local url = node:field('url')[1]
  local desc = node:field('desc')[1]
  local this = setmetatable({}, { __index = OrgHyperlink })
  this.url = OrgLinkUrl:new(vim.treesitter.get_node_text(url, source))
  this.desc = desc and vim.treesitter.get_node_text(desc, source)
  this.range = Range.from_node(node)
  return this
end

---Get hyperlink under current cursor position by parsing the treesitter node
---@return OrgHyperlink | nil
function OrgHyperlink.at_cursor()
  local link_node = ts_utils.closest_node(ts_utils.get_node(), { 'link', 'link_desc' })
  if not link_node then
    return OrgHyperlink.from_line_at_cursor()
  end
  return OrgHyperlink.from_node(link_node, vim.api.nvim_get_current_buf())
end

return OrgHyperlink
