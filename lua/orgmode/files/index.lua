local utils = require('orgmode.utils')
local config = require('orgmode.config')
local IndexedHeadline = require('orgmode.files.indexed_headline')
local OrgFile = require('orgmode.files.file')
local INDEX_VERSION = 5

---@class OrgIndex
---@field path string
---@field data table|nil
local OrgIndex = {}
OrgIndex.__index = OrgIndex

function OrgIndex:new()
  return setmetatable({
    path = vim.fn.stdpath('cache') .. '/orgmode/agenda_index.json',
    data = nil,
  }, self)
end

---@return table|nil
function OrgIndex:load()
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
  if not ok or not data or data.version ~= INDEX_VERSION then
    return nil
  end

  self.data = data
  return data
end

function OrgIndex:save()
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

---@return table data, boolean changed
function OrgIndex:build_or_load(file_paths)
  local todo_lookup = self:_build_todo_lookup()

  local existing = self:load()
  if existing then
    local dirty = self:_update_existing(existing, file_paths, todo_lookup)
    if dirty then
      self:save()
    end
    return existing, dirty
  end

  return self:build(file_paths, todo_lookup), true
end

---@param file_paths string[]
---@param todo_lookup? table<string, string>
function OrgIndex:build(file_paths, todo_lookup)
  todo_lookup = todo_lookup or self:_build_todo_lookup()
  self.data = { version = INDEX_VERSION, files = {} }

  for _, filepath in ipairs(file_paths) do
    if not filepath:match('%.org_archive$') then
      self.data.files[filepath] = self:_parse_file(filepath, todo_lookup)
    end
  end

  self:save()
  return self.data
end

function OrgIndex:rebuild_file(filename, lines)
  if not self.data then
    return
  end
  local todo_lookup = self:_build_todo_lookup()
  local old_mtime = self.data.files[filename] and self.data.files[filename].mtime or 0
  if lines then
    local file_data = self:_parse_lines(lines, todo_lookup, filename)
    file_data.mtime = old_mtime
    self.data.files[filename] = file_data
  else
    self.data.files[filename] = self:_parse_file(filename, todo_lookup)
    self:save()
  end
end

function OrgIndex:remove_file(filename)
  if not self.data then
    return
  end
  self.data.files[filename] = nil
  self:save()
end

---@return OrgIndexedHeadline[]
function OrgIndex:get_all_headlines()
  if not self.data then
    return {}
  end
  local result = {}
  local file_list = vim.tbl_keys(self.data.files)
  table.sort(file_list)
  for i, filepath in ipairs(file_list) do
    local file_data = self.data.files[filepath]
    file_data._index = i
    for _, hl in ipairs(file_data.headlines) do
      table.insert(result, IndexedHeadline:new(hl, filepath, file_data))
    end
  end
  return result
end

---@return string|nil, number|nil
function OrgIndex:find_clocked()
  if not self.data then
    return nil
  end
  for filepath, file_data in pairs(self.data.files) do
    for _, hl in ipairs(file_data.headlines) do
      if hl.is_clocked then
        return filepath, hl.line
      end
    end
  end
  return nil
end

---@return table<string, number[]>  filepath -> list of line numbers with clocks
function OrgIndex:get_clocked_headlines()
  if not self.data then
    return {}
  end
  local result = {}
  for filepath, file_data in pairs(self.data.files) do
    for _, hl in ipairs(file_data.headlines) do
      if hl.has_clocks then
        if not result[filepath] then
          result[filepath] = {}
        end
        table.insert(result[filepath], hl.line)
      end
    end
  end
  return result
end

---@param property_name string
---@param term string
---@return string|nil, number|nil  filepath, line_nr (nil line_nr means file-level property)
function OrgIndex:find_by_property(property_name, term)
  if not self.data then
    return nil
  end
  local key = property_name:upper()
  local term_lower = term:lower()
  for filepath, file_data in pairs(self.data.files) do
    if file_data.properties and file_data.properties[key]
      and file_data.properties[key]:lower() == term_lower then
      return filepath, nil
    end
    for _, hl in ipairs(file_data.headlines) do
      local val = hl.properties and hl.properties[key]
      if val and val:lower() == term_lower then
        return filepath, hl.line
      end
    end
  end
  return nil
end

---@private
function OrgIndex:_build_todo_lookup()
  local todo_keywords = config:get_todo_keywords()
  local lookup = {}
  for _, kw in pairs(todo_keywords:keys()) do
    lookup[kw.value] = kw.type
  end
  return lookup
end

---@private
function OrgIndex:_update_existing(existing, file_paths, todo_lookup)
  local dirty = false
  local path_set = {}
  for _, p in ipairs(file_paths) do
    if not p:match('%.org_archive$') then
      path_set[p] = true
      local file_data = existing.files[p]
      local stat = vim.uv.fs_stat(p)
      local mtime = stat and stat.mtime.sec or 0
      if not file_data or file_data.mtime ~= mtime then
        existing.files[p] = self:_parse_file(p, todo_lookup)
        dirty = true
      end
    end
  end
  for filepath, _ in pairs(existing.files) do
    if not path_set[filepath] then
      existing.files[filepath] = nil
      dirty = true
    end
  end
  return dirty
end

---@private
---@param filepath string
---@param todo_lookup table<string, string>
---@return table
function OrgIndex:_parse_file(filepath, todo_lookup)
  local f = io.open(filepath, 'r')
  if not f then
    return { mtime = 0, category = '', filetags = {}, headlines = {} }
  end

  local stat = vim.uv.fs_stat(filepath)
  local mtime = stat and stat.mtime.sec or 0
  local lines = {}
  for line in f:lines() do
    table.insert(lines, line)
  end
  f:close()

  local result = self:_parse_lines(lines, todo_lookup, filepath)
  result.mtime = mtime
  return result
end

---@private
---@param lines string[]
---@param todo_lookup table<string, string>
---@param filepath? string
---@return table
function OrgIndex:_parse_lines(lines, todo_lookup, filepath)
  local default_category = filepath and OrgFile.get_default_category(filepath) or ''
  local file_category
  local file_title = nil -- #+TITLE directive
  local file_tags = {}
  local file_noinherit_tags = {}
  local file_noinherit_all = false  -- Flag to exclude all FILETAGS
  local disable_filetags_filter = nil -- For agenda tags view filtering
  local file_properties = {}
  local headlines = {}

  local in_properties = false
  local in_file_properties = false
  local in_logbook = false
  local in_block = false
  local current_headline = nil
  local current_properties = {}
  local tag_stack = {}

  for line_nr, line in ipairs(lines) do
    if line:match('^#%+BEGIN_') then
      in_block = true
    elseif line:match('^#%+END_') then
      in_block = false
    end

    if in_block then
      goto continue
    end

    if not current_headline then
      local directive, value = line:match('^%s*#%+([%a_]+):%s*(.-)%s*$')
      if directive then
        directive = directive:lower()
        if directive == 'category' then
          file_category = file_category or value
          goto continue
        elseif directive == 'title' then
          file_title = file_title or value
          goto continue
        end
      end
    end

    local ftags = line:match('^%s*#%+FILETAGS:%s*(.-)%s*$')
    if ftags then
      file_tags = utils.parse_tags_string(ftags)
      goto continue
    end

    local disable_filter = line:match('^%s*#%+DISABLE_FILETAGS_FILTER:%s*(.-)%s*$')
    if disable_filter then
      if disable_filter == '' then
        disable_filetags_filter = {} -- Empty means disable all
      else
        disable_filetags_filter = utils.parse_tags_string(disable_filter)
      end
      goto continue
    end

    local noinherit = line:match('^%s*#%+NOINHERIT:%s*(.-)%s*$')
    if noinherit then
      local noinherit_val = noinherit:lower()
      -- If value is empty, 't', or 'true', exclude all FILETAGS
      if noinherit_val == '' or noinherit_val == 't' or noinherit_val == 'true' then
        file_noinherit_all = true
      else
        -- Otherwise, parse as specific tags to exclude
        file_noinherit_tags = utils.parse_tags_string(noinherit)
      end
      goto continue
    end

    -- File-level properties drawer (before first headline)
    -- Note: directives can appear before or after file-level properties
    if not current_headline then
      if line:match('^%s*:PROPERTIES:') then
        in_file_properties = true
        goto continue
      elseif in_file_properties and line:match('^%s*:END:') then
        in_file_properties = false
        goto continue
      elseif in_file_properties then
        -- Skip property lines, don't parse as directives
        local key, val = line:match('^%s*:(%S+):%s*(.-)%s*$')
        if key and val then
          file_properties[key:upper()] = val
        end
        goto continue
      end
    end

    local stars, rest = line:match('^(%*+)%s+(.*)')
    if stars then
      if current_headline then
        current_headline.properties = current_properties
        table.insert(headlines, current_headline)
      end

      local level = #stars
      local todo, todo_type, title, priority, tags = self:_parse_headline_line(rest, todo_lookup)

      while #tag_stack > 0 and tag_stack[#tag_stack].level >= level do
        table.remove(tag_stack)
      end

      -- Pre-scan properties drawer to get NOINHERIT before computing inherited tags
      local noinherit_all = false
      local noinherit_tags = {}
      local next_line_idx = line_nr + 1
      local in_props = false
      while next_line_idx <= #lines do
        local next_line = lines[next_line_idx]
        if next_line:match('^%s*:PROPERTIES:') then
          in_props = true
        elseif in_props and next_line:match('^%s*:END:') then
          break
        elseif in_props then
          local key, val = next_line:match('^%s*:(%S+):%s*(.-)%s*$')
          if key and key:upper() == 'NOINHERIT' then
            local noinherit_val = val:lower()
            if noinherit_val == '' or noinherit_val == 't' or noinherit_val == 'true' then
              noinherit_all = true
            else
              noinherit_tags = utils.parse_tags_string(val)
            end
            break -- Found NOINHERIT, no need to continue scanning
          end
        elseif not next_line:match('^%s*') then
          -- Non-indented line, properties drawer won't appear
          break
        end
        next_line_idx = next_line_idx + 1
      end

      local all_tags_map = {}
      -- First, collect all potential inherited tags (FILETAGS + parent tags)
      local inherited_tags_map = {}

      -- Add FILETAGS to inherited tags
      for _, t in ipairs(file_tags) do
        local should_exclude = file_noinherit_all or vim.tbl_contains(file_noinherit_tags, t)
        if not should_exclude then
          inherited_tags_map[t] = true
        end
      end

      -- Add parent tags from tag_stack
      for _, entry in ipairs(tag_stack) do
        for _, t in ipairs(entry.tags) do
          inherited_tags_map[t] = true
        end
      end

      -- Now apply NOINHERIT exclusions from all parents
      for _, entry in ipairs(tag_stack) do
        if entry.noinherit_all then
          -- Parent excludes all its tags - remove all tags that came from this parent
          -- Since we can't distinguish source, exclude all inherited tags
          inherited_tags_map = {}
          break
        elseif entry.noinherit_tags and #entry.noinherit_tags > 0 then
          -- Parent excludes specific tags
          for _, excluded_tag in ipairs(entry.noinherit_tags) do
            inherited_tags_map[excluded_tag] = nil
          end
        end
      end

      -- Copy inherited tags to all_tags_map
      for t, _ in pairs(inherited_tags_map) do
        all_tags_map[t] = true
      end
      local own_tags_list = {}
      for _, t in ipairs(tags) do
        all_tags_map[t] = true
        own_tags_list[t] = true
      end

      current_properties = {}
      local parent = tag_stack[#tag_stack]
      current_headline = {
        line = line_nr,
        level = level,
        todo = todo,
        todo_type = todo_type,
        title = title,
        priority = priority,
        tags = vim.tbl_keys(all_tags_map),
        own_tags = vim.tbl_keys(own_tags_list),
        category = parent and parent.headline.category or file_category or default_category,
        properties = {},
        dates = {},
        active_dates = {},
        is_clocked = false,
        has_clocks = false,
        archived = all_tags_map['ARCHIVE'] ~= nil,
      }

      -- Store all tags (including inherited) and NOINHERIT info in tag_stack
      -- This ensures children can properly filter inherited tags based on parent's NOINHERIT
      table.insert(tag_stack, {
        level = level,
        headline = current_headline,
        tags = vim.tbl_keys(all_tags_map),  -- Store all tags, not just own_tags
        noinherit_all = noinherit_all,
        noinherit_tags = noinherit_tags
      })
      in_properties = false
      in_logbook = false
      self:_extract_active_dates(rest, current_headline.active_dates)
      goto continue
    end

    if not current_headline then
      goto continue
    end

    local deadline = line:match('^%s*DEADLINE:%s*(<[^>]+>)')
    if deadline then
      current_headline.dates.DEADLINE = deadline
      goto continue
    end

    local scheduled = line:match('^%s*SCHEDULED:%s*(<[^>]+>)')
    if scheduled then
      current_headline.dates.SCHEDULED = scheduled
      goto continue
    end

    local closed = line:match('^%s*CLOSED:%s*(%[[^%]]+%])')
    if closed then
      current_headline.dates.CLOSED = closed
      goto continue
    end

    if line:match('^%s*:PROPERTIES:') then
      in_properties = true
      goto continue
    elseif line:match('^%s*:LOGBOOK:') then
      in_logbook = true
      goto continue
    elseif in_properties and line:match('^%s*:END:') then
      in_properties = false
      goto continue
    elseif in_logbook and line:match('^%s*:END:') then
      in_logbook = false
      goto continue
    elseif in_properties then
      local key, val = line:match('^%s*:(%S+):%s*(.-)%s*$')
      if key and val then
        current_properties[key:upper()] = val
        if key:upper() == 'CATEGORY' then
          current_headline.category = val
        elseif key:upper() == 'NOINHERIT' then
          -- Handle NOINHERIT property
          local noinherit_val = val:lower()
          if noinherit_val == '' or noinherit_val == 't' or noinherit_val == 'true' then
            -- Mark that all tags from this headline should not be inherited
            if #tag_stack > 0 then
              tag_stack[#tag_stack].noinherit_all = true
            end
          else
            -- Parse specific tags to exclude
            local excluded_tags = utils.parse_tags_string(val)
            if #tag_stack > 0 then
              tag_stack[#tag_stack].noinherit_tags = excluded_tags
            end
          end
        end
      end
    elseif in_logbook then
      local clock_rest = line:match('^%s*CLOCK:%s*(.*)')
      if clock_rest then
        current_headline.has_clocks = true
        if not clock_rest:match('%-%-') then
          current_headline.is_clocked = true
        end
      end
    else
      self:_extract_active_dates(line, current_headline.active_dates)
    end

    ::continue::
  end

  if current_headline then
    current_headline.properties = current_properties
    table.insert(headlines, current_headline)
  end

  return {
    title = file_title,
    category = file_category or default_category,
    filetags = file_tags,
    disable_filetags_filter = disable_filetags_filter,
    properties = file_properties,
    headlines = headlines,
  }
end

---@private
function OrgIndex:_extract_active_dates(line, result)
  local i = 1
  while i <= #line do
    local s, e = line:find('<(%d%d%d%d%-%d%d%-%d%d[^>]-)>', i)
    if not s then
      break
    end
    local after = line:sub(e + 1)
    local rs = after:find('^%-%-%s*<%d%d%d%d%-%d%d%-%d%d')
    if rs then
      local full_e = after:find('>', rs)
      if full_e then
        table.insert(result, line:sub(s, e + full_e))
        i = e + full_e + 1
      else
        table.insert(result, line:sub(s, e))
        i = e + 1
      end
    else
      table.insert(result, line:sub(s, e))
      i = e + 1
    end
  end
end

---@private
function OrgIndex:_parse_headline_line(rest, todo_lookup)
  local tags = {}
  local title = rest

  local tag_match = title:match('%s+:([%w_@#%%:]+):%s*$')
  if tag_match then
    tags = utils.parse_tags_string(':' .. tag_match .. ':')
    title = title:gsub('%s+:[%w_@#%%:]+:%s*$', '')
  end

  local first_word = title:match('^(%S+)')
  local todo = nil
  local todo_type = nil
  if first_word and todo_lookup[first_word] then
    todo = first_word
    todo_type = todo_lookup[first_word]
    title = title:sub(#first_word + 2)
  end

  local prio = title:match('^%s*%[#([ABC])%]')
  local priority = ''
  if prio then
    priority = prio
    title = title:gsub('^%s*%#[^%]]+%]', '')
  end

  title = title:match('^%s*(.-)%s*$') or ''

  return todo, todo_type, title, priority, tags
end

return OrgIndex
