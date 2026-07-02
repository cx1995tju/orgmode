--- Helpers for working with orgmode folds. Currently provides a command to
--- collapse every PROPERTIES / LOGBOOK / custom drawer in the buffer without
--- touching headline folds.

local DRAWERS_QUERY = [[
(property_drawer) @drawer
(drawer) @drawer
]]

local OrgFolds = {}

--- Fold (collapse) every drawer in the buffer: PROPERTIES, LOGBOOK and any
--- custom `:NAME:` drawer. Headline folds are left untouched, so this composes
--- with the usual zR / zr / zM commands. Folds are window-local, so this only
--- affects windows that currently display the buffer (run it in each window).
---@param bufnr? number default: current buffer
---@return integer count number of drawers folded
function OrgFolds.fold_drawers(bufnr)
  bufnr = bufnr or 0
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return 0
  end
  if vim.bo[bufnr].filetype ~= 'org' then
    return 0
  end

  local ok_parser, parser = pcall(vim.treesitter.get_parser, bufnr, 'org')
  if not ok_parser or not parser then
    return 0
  end
  local trees = parser:parse()
  local tree = trees and trees[1]
  if not tree or tree:root():has_error() then
    return 0
  end

  local ok_query, query = pcall(vim.treesitter.query.parse, 'org', DRAWERS_QUERY)
  if not ok_query or not query then
    return 0
  end

  -- Collect 1-indexed inclusive line ranges first; mutating folds while
  -- iterating the tree is harmless here, but a stable list reads cleaner.
  local ranges = {}
  for _, node in query:iter_captures(tree:root(), bufnr, 0, -1) do
    local start_row, _, end_row, end_col = node:range()
    local start_line = start_row + 1
    -- node:range() returns an exclusive end; convert to inclusive 1-indexed end.
    local end_line = (end_col == 0) and end_row or (end_row + 1)
    if end_line < start_line then
      end_line = start_line
    end
    table.insert(ranges, { start_line, end_line })
  end

  local count = 0
  for _, range in ipairs(ranges) do
    -- `:N,Mfoldclose` closes the fold containing that range. Drawers nested
    -- inside an already-closed section are hidden anyway, so a pcall guards
    -- the E490 "No fold found" that can surface for those lines.
    local closed = pcall(vim.cmd, ('%d,%dfoldclose'):format(range[1], range[2]))
    if closed then
      count = count + 1
    end
  end

  return count
end

return OrgFolds
