local config = require('orgmode.config')
local actions = require('orgmode.config.mappings')
local utils = require('orgmode.utils')

local M = {}

local function shortcut(category, action)
  if type(action) == 'table' then
    return action[1], action[2]
  end
  local keys = config.mappings[category][action]
  local description = actions[category][action].help_desc
  if type(keys) == 'table' then
    description = keys.desc or description
    keys = table.concat(keys, ', ')
  end
  if not keys or keys == '' then
    return
  end
  local leader = vim.g.mapleader or '\\'
  keys = keys:gsub('<prefix>', function()
    return config.mappings.prefix
  end)
  keys = keys:gsub('<[Ll]eader>', function()
    return leader == ' ' and '<Space>' or leader
  end)
  return keys, description
end

local function column(category, sections)
  local blocks, width = {}, 0
  for _, section in ipairs(sections) do
    local rows, key_width = {}, 0
    for i = 2, #section do
      local keys, description = shortcut(section.category or category, section[i])
      if keys then
        key_width = math.max(key_width, vim.api.nvim_strwidth(keys))
        table.insert(rows, { keys, description })
      end
    end
    if #rows > 0 then
      local block = { '', '  __' .. section[1] .. '__' }
      width = math.max(width, 2 + vim.api.nvim_strwidth(section[1]))
      for _, row in ipairs(rows) do
        local text = '  `' .. utils.pad_right(row[1], key_width) .. '`  ' .. row[2]
        table.insert(block, text)
        width = math.max(width, vim.api.nvim_strwidth(text) - 2)
      end
      table.insert(blocks, block)
    end
  end
  return blocks, width
end

local function join_columns(content, left, right, width)
  for i = 1, math.max(#left, #right) do
    local row = left[i] or ''
    if right[i] and right[i] ~= '' then
      -- The help syntax conceals the heading and key delimiters.
      local hidden = row:find('^  __') and 4 or (row ~= '' and 2 or 0)
      row = utils.pad_right(row, width + hidden + 2) .. right[i]
    end
    table.insert(content, row)
  end
end

function M.append_sections(content, category, left, right)
  local a, left_width = column(category, left)
  local b, right_width = column(category, right)
  if #a == 0 or #b == 0 or left_width + right_width + 10 > vim.o.columns then
    for _, block in ipairs(vim.list_extend(a, b)) do
      vim.list_extend(content, block)
    end
  elseif #a == #b then
    -- Keep the two section headings on the same row despite disabled mappings.
    for i, block in ipairs(a) do
      join_columns(content, block, b[i], left_width)
    end
  else
    join_columns(content, utils.flatten(a), utils.flatten(b), left_width)
  end
  return content
end

function M.content(category, title, left, right)
  local content = { '  **' .. title .. '**', '  `q / Esc`  Close help     `j / k`  Scroll     `/`  Search' }
  return M.append_sections(content, category, left, right)
end

return M
