local utils = require('orgmode.utils')

---@class OrgTagIndex
---@field path string
---@field data table|nil
local OrgTagIndex = {}
OrgTagIndex.__index = OrgTagIndex

function OrgTagIndex:new()
  return setmetatable({
    path = vim.fn.stdpath('cache') .. '/orgmode/tag_index.json',
    data = nil,
  }, self)
end

---@return table|nil
function OrgTagIndex:load()
  if self.data then
    return self.data
  end

  local f = io.open(self.path, 'r')
  if not f then
    return nil
  end
  local content = f:read('*a')
  f:close()

  local ok, data = pcall(vim.json.decode, content)
  if not ok or not data or data.version ~= 1 then
    return nil
  end

  self.data = data
  return data
end

function OrgTagIndex:save()
  if not self.data then
    return
  end
  local dir = vim.fn.fnamemodify(self.path, ':h')
  vim.fn.mkdir(dir, 'p')
  local ok, json = pcall(vim.json.encode, self.data)
  if not ok then
    return
  end
  local f = io.open(self.path, 'w')
  if f then
    f:write(json)
    f:close()
  end
end

--- Build tag index from orgmode headline index
---@param org_index table Orgmode's index object
function OrgTagIndex:build_from_org_index(org_index)
  local indexed_headlines = org_index:get_all_headlines()

  self.data = {
    version = 1,
    tags = {},
    built_at = os.time(),
  }

  for _, headline in ipairs(indexed_headlines) do
    -- Skip archived headlines
    if headline:is_archived() then
      goto continue
    end

    local filename = headline._filename
    local line = headline._data.line
    local title = headline:get_title()
    local todo = headline:get_todo() or ''
    local priority = headline:get_priority() or ''
    local level = headline:get_level()

    -- Direct access to tags data
    local headline_data = headline._data
    if headline_data and headline_data.tags then
      for _, tag in ipairs(headline_data.tags) do
        if not self.data.tags[tag] then
          self.data.tags[tag] = {
            count = 0,
            files = {},
            headlines = {},
          }
        end

        self.data.tags[tag].count = self.data.tags[tag].count + 1
        self.data.tags[tag].files[filename] = true

        -- Store headline reference (for preview)
        table.insert(self.data.tags[tag].headlines, {
          filename = filename,
          line = line,
          title = title,
          todo = todo,
          priority = priority,
          level = level,
        })
      end
    end

    ::continue::
  end

  -- Convert files sets to arrays
  for tag, info in pairs(self.data.tags) do
    info.files = vim.tbl_keys(info.files)
  end

  self:save()
  return self.data
end

--- Update tag index for a specific file
---@param filename string
---@param org_index table Orgmode's index object
function OrgTagIndex:update_file(filename, org_index)
  if not self.data then
    return
  end

  -- Remove old entries for this file
  for tag, info in pairs(self.data.tags) do
    -- Remove file from files list
    info.files = vim.tbl_filter(function(f)
      return f ~= filename
    end, info.files)

    -- Remove headlines from this file
    info.headlines = vim.tbl_filter(function(h)
      return h.filename ~= filename
    end, info.headlines)

    -- Update count
    info.count = #info.headlines

    -- Remove tag if no headlines left
    if info.count == 0 then
      self.data.tags[tag] = nil
    end
  end

  -- Add new entries from orgmode index
  local indexed_headlines = org_index:get_all_headlines()

  for _, headline in ipairs(indexed_headlines) do
    if headline._filename == filename and not headline:is_archived() then
      local line = headline._data.line
      local title = headline:get_title()
      local todo = headline:get_todo() or ''
      local priority = headline:get_priority() or ''
      local level = headline:get_level()

      local headline_data = headline._data
      if headline_data and headline_data.tags then
        for _, tag in ipairs(headline_data.tags) do
          if not self.data.tags[tag] then
            self.data.tags[tag] = {
              count = 0,
              files = {},
              headlines = {},
            }
          end

          self.data.tags[tag].count = self.data.tags[tag].count + 1

          -- Add file to list if not already there
          if not vim.tbl_contains(self.data.tags[tag].files, filename) then
            table.insert(self.data.tags[tag].files, filename)
          end

          table.insert(self.data.tags[tag].headlines, {
            filename = filename,
            line = line,
            title = title,
            todo = todo,
            priority = priority,
            level = level,
          })
        end
      end
    end
  end

  self.data.built_at = os.time()
  self:save()
end

--- Get all tags with counts
---@return table[]
function OrgTagIndex:get_all_tags()
  if not self.data then
    return {}
  end

  local result = {}
  for tag, info in pairs(self.data.tags) do
    table.insert(result, {
      tag = tag,
      count = info.count,
      files = info.files,
    })
  end

  return result
end

--- Get headlines for a specific tag
---@param tag string
---@return table[]
function OrgTagIndex:get_headlines_for_tag(tag)
  if not self.data or not self.data.tags[tag] then
    return {}
  end

  return self.data.tags[tag].headlines
end

--- Build or load tag index
---@param org_index table Orgmode's index object
---@param force? boolean Force rebuild
function OrgTagIndex:build_or_load(org_index, force)
  local existing = self:load()

  if existing and not force then
    -- Check if org files have been modified since last build
    local org_mtime = self:_get_org_index_mtime(org_index)
    if org_mtime and org_mtime <= existing.built_at then
      return existing
    end
  end

  return self:build_from_org_index(org_index)
end

---@private
function OrgTagIndex:_get_org_index_mtime(org_index)
  -- Get the most recent file modification time from org index
  local max_mtime = 0
  if org_index.data and org_index.data.files then
    for filepath, file_data in pairs(org_index.data.files) do
      if file_data.mtime and file_data.mtime > max_mtime then
        max_mtime = file_data.mtime
      end
    end
  end
  return max_mtime
end

return OrgTagIndex