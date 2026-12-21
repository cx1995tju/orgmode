local M = {}

-- Build fold levels from the rendered hierarchy. A sibling with children
-- starts a separate fold even when the preceding fold has the same level.
local function build(bufnr, views)
  local levels, branches, max_level = {}, {}, 0
  local text = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  for row = 1, #text do
    levels[row] = 0
  end
  for index, view in ipairs(views) do
    local lines = view:get_lines()
    local paths = { [0] = tostring(index) }
    local seen = {}
    for i, line in ipairs(lines) do
      local row, depth = line.line_nr, line.metadata.depth
      if depth then
        local child_depth = lines[i + 1] and lines[i + 1].metadata.depth
        if child_depth and child_depth > depth then
          levels[row] = '>' .. (depth + 1)
          max_level = math.max(max_level, depth + 1)
          -- Identify branches by their path, so a refresh can move a fold
          -- with its parent instead of closing an unrelated row.
          -- The branch may change between ├─ and └─ as siblings come and go.
          local prefix = line.metadata.prefix
          local label = prefix and text[row]:sub(#prefix + 2) or text[row]
          -- In a calendar overview the first task shares the date's fold row.
          if line.metadata.agenda_day then
            label = line.metadata.agenda_day:format('%Y-%m-%d')
          end
          local path = paths[depth] .. '\n' .. label
          seen[path] = (seen[path] or 0) + 1
          paths[depth + 1] = path .. '\n' .. seen[path]
          table.insert(branches, { row = row, key = paths[depth + 1], level = depth + 1 })
        else
          levels[row] = depth
        end
      end
    end
  end
  return levels, branches, max_level
end

function M.save(win, previous, views, filter)
  if not previous or previous.views ~= views or previous.filter ~= filter then
    return
  end
  return vim.api.nvim_win_call(win, function()
    local level = vim.wo.foldlevel
    local state = { overrides = {} }
    if level < previous.max_level then
      state.level = level
    end
    for _, branch in ipairs(previous.branches) do
      local closed = vim.fn.foldclosed(branch.row)
      if closed == -1 or closed == branch.row then
        local collapsed = closed == branch.row
        if collapsed ~= (branch.level > level) then
          state.overrides[branch.key] = collapsed
        end
      end
    end
    return state
  end)
end

function M.apply(win, views, filter, state)
  local levels, branches, max_level = build(vim.api.nvim_win_get_buf(win), views)
  vim.api.nvim_win_call(win, function()
    vim.b.org_agenda_folds = levels
    vim.opt_local.foldexpr = 'get(b:org_agenda_folds, v:lnum - 1, 0)'
    vim.opt_local.foldmethod = 'expr'
    vim.opt_local.foldtext = [[getline(v:foldstart) . ' … (' . (v:foldend - v:foldstart) . ')']]
    vim.opt_local.foldminlines = 1
    vim.opt_local.foldlevel = math.min(state and state.level or max_level, max_level)
    vim.opt_local.foldenable = true
    vim.cmd('normal! zX')
    if state then
      for _, branch in ipairs(branches) do
        local closed = state.overrides[branch.key]
        if closed ~= nil then
          vim.cmd(branch.row .. (closed and 'foldclose' or 'foldopen'))
        end
      end
    end
  end)
  return { views = views, filter = filter, branches = branches, max_level = max_level }
end

return M
