-- Display labels are independent of the path-derived categories used by filters.
local M = {}

local function explicit(category)
  local value = vim.trim(category or '')
  return value ~= '' and value or nil
end

-- A repeated parent label would obscure the file or folder's identity.
---@param path string
---@param category? string
---@param parent? string
---@return string
function M.file(path, category, parent)
  local name = vim.fs.basename(path)
  category = explicit(category)
  if category and (not parent or vim.fn.tolower(category) ~= vim.fn.tolower(parent)) then
    return category
  end
  return name == 'index.org' and vim.fs.basename(vim.fs.dirname(path)) or name
end

local function file_category(headline)
  local data = rawget(headline, '_file_data')
  if data then
    return data.has_explicit_category and data.category or nil
  end
  return headline.file:get_directive('category')
end

---@param headline OrgHeadline|OrgIndexedHeadline|OrgIndexedFileHeadline
---@param parent? string
---@return string
function M.source(headline, parent)
  return M.file(headline.file.filename, file_category(headline), parent)
end

-- Only a category group or calendar entry can take its label from a heading.
-- Directory branches and file matches always use the file's own directive.
---@param headline OrgHeadline|OrgIndexedHeadline|OrgIndexedFileHeadline
---@return string label, string? category
function M.entry(headline)
  local category
  local data = rawget(headline, '_data')
  if data then
    category = data.category_override and data.category
  elseif not rawget(headline, 'is_file_level') then
    category = headline:get_property('CATEGORY', true)
  end
  category = explicit(category) or explicit(file_category(headline))
  return category or M.file(headline.file.filename), category
end

-- An index can name a folder even if none of its headlines matched.
---@param files OrgFiles
---@param path string
---@param parent? string
---@return string label, string? filename
function M.directory(files, path, parent)
  local filename = vim.fs.joinpath(path, 'index.org')
  local data = files.index and files.index.data
  local category
  if data then
    local entry = data.files[filename]
    category = entry and entry.has_explicit_category and entry.category
  else
    local file = files.files[filename]
    category = file and file:get_directive('category')
  end
  return M.file(filename, category, parent):gsub('/+$', ''), explicit(category) and filename or nil
end

return M
