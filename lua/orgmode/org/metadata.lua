--- Shared metadata detection for the viewer / hide_metadata features.
---
--- A line counts as "metadata" when it is either:
---   * inside a drawer (PROPERTIES, LOGBOOK, any custom `:NAME:` drawer), or
---   * a planning line: a line whose first non-blank token is DEADLINE /
---     SCHEDULED / CLOSED followed by `:`.
---
--- Planning lines are matched with a regex rather than the treesitter `plan`
--- node on purpose: org-mode only treats the *first* planning line after a
--- headline as the `plan` node, so a headline that splits DEADLINE and
--- SCHEDULED onto two lines (common in real files) leaves the second keyword as
--- plain body text. The regex catches every such line regardless of position.

local OrgMetadata = {}

OrgMetadata.DRAWERS_QUERY = [[
(property_drawer) @d
(drawer) @d
]]

local PLANNING_KEYWORDS = { DEADLINE = true, SCHEDULED = true, CLOSED = true }

--- True if {line} is a planning line: DEADLINE / SCHEDULED / CLOSED as the first
--- non-blank token, followed by `:`. Handles both unindented `DEADLINE: ...` and
--- indented `   DEADLINE: ...`. Lua patterns have no alternation, so we capture
--- the leading uppercase word and check membership instead of using `A|B|C`.
---@param line string|nil
---@return boolean
function OrgMetadata.is_planning_line(line)
  if line == nil then
    return false
  end
  local kw = line:match('^%s*(%u+)%s*:')
  return kw ~= nil and PLANNING_KEYWORDS[kw] == true
end

---@param bufnr number
---@return table<number, boolean> set of 1-indexed lines that are metadata
function OrgMetadata.metadata_lines(bufnr)
  local skip = {}

  local ok, parser = pcall(vim.treesitter.get_parser, bufnr, 'org')
  if ok and parser then
    local trees = parser:parse()
    local tree = trees and trees[1]
    if tree and not tree:root():has_error() then
      local qok, query = pcall(vim.treesitter.query.parse, 'org', OrgMetadata.DRAWERS_QUERY)
      if qok and query then
        for _, node in query:iter_captures(tree:root(), bufnr, 0, -1) do
          local start_row, _, end_row, end_col = node:range()
          local last_row = (end_col == 0) and (end_row - 1) or end_row
          for r = start_row, last_row do
            skip[r + 1] = true
          end
        end
      end
    end
  end

  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  for i, line in ipairs(lines) do
    if OrgMetadata.is_planning_line(line) then
      skip[i] = true
    end
  end

  return skip
end

return OrgMetadata
