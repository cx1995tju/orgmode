local config = require('orgmode.config')
local AgendaView = require('orgmode.agenda.view.init')
local Files = require('orgmode.files')
local AgendaLine = require('orgmode.agenda.view.line')
local AgendaFilter = require('orgmode.agenda.filter')
local AgendaLineToken = require('orgmode.agenda.view.token')
local markers = require('orgmode.agenda.markers')
local names = require('orgmode.files.display_name')
local build_file_tree = require('orgmode.agenda.file_tree')
local utils = require('orgmode.utils')
local agenda_highlights = require('orgmode.colors.highlights')
local hl_map = agenda_highlights.get_agenda_hl_map()
local SortingStrategy = require('orgmode.agenda.sorting_strategy')
local Promise = require('orgmode.utils.promise')

---@class OrgAgendaTodosTypeOpts
---@field files OrgFiles
---@field highlighter OrgHighlighter
---@field agenda_filter OrgAgendaFilter
---@field filter? string
---@field tag_filter? string
---@field category_filter? string
---@field agenda_files string | string[] | nil
---@field header? string
---@field subheader? string
---@field todo_only? boolean
---@field sorting_strategy? OrgAgendaSortingStrategy[]
---@field remove_tags? boolean
---@field id? string

---@class OrgAgendaTodosType:OrgAgendaViewType
---@field grouping 'category'|'directory'|'none'
---@field _file_headline_matches? fun(self: OrgAgendaTodosType, entry: OrgFileHeadline|OrgIndexedFileHeadline): boolean
---@field requires_file_contents? boolean
---@field files OrgFiles
---@field highlighter OrgHighlighter
---@field agenda_filter OrgAgendaFilter
---@field filter? OrgAgendaFilter
---@field tag_filter? string
---@field category_filter? string
---@field agenda_files string | string[] | nil
---@field header? string
---@field subheader? string
---@field bufnr? number
---@field todo_only? boolean
---@field sorting_strategy? OrgAgendaSortingStrategy[]
---@field remove_tags? boolean
---@field valid_filters OrgAgendaFilter[]
---@field id? string
local OrgAgendaTodosType = { group_by_parent = true }
OrgAgendaTodosType.__index = OrgAgendaTodosType

---@param opts OrgAgendaTodosTypeOpts
function OrgAgendaTodosType:new(opts)
  local this = setmetatable({
    grouping = 'category',
    files = opts.files,
    highlighter = opts.highlighter,
    agenda_filter = opts.agenda_filter,
    filter = opts.filter and AgendaFilter:new():parse(opts.filter, true) or nil,
    tag_filter = opts.tag_filter and AgendaFilter:new({ types = { 'tags' } }):parse(opts.tag_filter, true) or nil,
    category_filter = opts.category_filter and AgendaFilter:new({ types = { 'categories' } })
      :parse(opts.category_filter, true) or nil,
    header = opts.header,
    subheader = opts.subheader,
    agenda_files = opts.agenda_files,
    todo_only = opts.todo_only == nil and true or opts.todo_only,
    sorting_strategy = vim.tbl_filter(function(strategy)
      return strategy ~= 'todo-state-up' and strategy ~= 'todo-state-down'
    end, opts.sorting_strategy or vim.tbl_get(config.org_agenda_sorting_strategy, 'todo') or {}),
    id = opts.id,
    remove_tags = utils.if_nil(opts.remove_tags, config.org_agenda_remove_tags),
  }, OrgAgendaTodosType)
  this.valid_filters = vim.tbl_filter(function(filter)
    return filter and true or false
  end, {
    this.filter,
    this.tag_filter,
    this.category_filter,
    this.agenda_filter,
  })

  this:_setup_agenda_files()
  return this
end

function OrgAgendaTodosType:prepare()
  return Promise.resolve(self)
end

function OrgAgendaTodosType:_setup_agenda_files()
  if not self.agenda_files then
    return
  end
  self.files = Files:new({
    paths = self.agenda_files,
    cache = true,
  }):load_sync(true)
end

function OrgAgendaTodosType:redo()
  if self.agenda_files then
    self.files:load_sync(true)
  end
end

function OrgAgendaTodosType:_get_header()
  if self.header then
    return self.header
  end
  return 'Global list of TODO items of type: ALL'
end

local function group_by_category(roots, outline)
  local groups, by_category = {}, {}
  for _, root in ipairs(roots) do
    local category = outline[root].key
    local group = by_category[category]
    if not group then
      group = { name = outline[root].name, roots = {} }
      by_category[category] = group
      table.insert(groups, group)
    end
    table.insert(group.roots, root)
  end
  return groups
end

local grouping_suffix = { category = '', directory = ' [Directory]', none = ' [Flat]' }

-- Only continue an ancestor's vertical guide if it has another visible sibling.
local function tree_position(parent, last)
  if not parent then
    return { depth = 0, indent = '' }
  end
  return {
    depth = parent.depth + 1,
    prefix = parent.indent .. (last and '└─' or '├─'),
    indent = parent.indent .. (last and '   ' or '│  '),
  }
end

local function add_prefix(line)
  if line.metadata.prefix then
    line:add_token(AgendaLineToken:new({ content = line.metadata.prefix, hl_group = '@org.agenda.tree' }))
  end
end

---@param bufnr? number
function OrgAgendaTodosType:render(bufnr)
  self.bufnr = bufnr or 0
  local roots, children, outline = self:_get_headlines()
  local agendaView = AgendaView:new({ bufnr = self.bufnr, highlighter = self.highlighter })

  -- If custom view and no headlines, return empty view
  -- Works only for custom agenda views (has id)
  if self.id and config.org_agenda_hide_empty_blocks and #roots == 0 then
    self.view = agendaView:render()
    return self.view
  end

  agendaView:add_line(AgendaLine:single_token({
    content = self:_get_header() .. grouping_suffix[self.grouping],
    hl_group = '@org.agenda.header',
  }))
  if self.subheader then
    agendaView:add_line(AgendaLine:single_token({
      content = self.subheader,
      hl_group = '@org.agenda.header',
    }))
  end

  local by_state = vim.list_extend({ 'todo-state-up' }, self.sorting_strategy)
  local function add_lines(siblings, parent, more_files)
    if #siblings > 1 then
      self:_sort(siblings, by_state)
    end
    for i, headline in ipairs(siblings) do
      local position = parent and tree_position(parent, i == #siblings and not more_files) or {}
      if rawget(headline, 'is_file_level') then
        position.file_label = names.source(headline, parent and parent.name)
      end
      agendaView:add_line(self:_build_line(headline, position))
      if children[headline] then
        add_lines(children[headline], position)
      end
    end
  end

  local function add_path(label, position, file, more_files)
    local roots = file and file.roots
    if roots and rawget(roots[1], 'is_file_level') then
      -- A FILETAGS match already provides a navigable row for this file.
      position.file_label = label
      agendaView:add_line(self:_build_line(roots[1], position))
      roots = children[roots[1]]
    else
      position.filename = file and file.filename
      local line = AgendaLine:new({ metadata = position })
      add_prefix(line)
      line:add_token(AgendaLineToken:new({
        content = label,
        hl_group = position.depth == 0 and '@org.agenda.category' or '@org.agenda.file',
      }))
      if roots and not self.remove_tags then
        line:add_tags(roots[1])
      end
      agendaView:add_line(line)
    end
    if roots then
      add_lines(roots, position, more_files)
    end
  end
  local function add_directory(dir, position, parent_name)
    local name
    if position then
      local filename
      name, filename = names.directory(self.files, dir.path, parent_name)
      local index = dir.index_file or (filename and { filename = filename })
      -- The index's top-level tasks share a level with the directory's files.
      add_path(name .. '/', position, index, #dir.children > 0)
    end
    for i, child in ipairs(dir.children) do
      local child_position = tree_position(position, i == #dir.children)
      if child.roots then
        add_path(names.source(child.roots[1], name), child_position, child)
      else
        add_directory(child, child_position, name)
      end
    end
  end
  if self.grouping == 'none' then
    add_lines(roots)
  elseif self.grouping == 'directory' then
    local tree = build_file_tree(roots)
    -- Omit the common prefix unless the directory has matching files of its own.
    add_directory(tree, tree.has_files and tree_position(nil) or nil)
  else
    for _, group in ipairs(group_by_category(roots, outline)) do
      local root = tree_position(nil)
      root.name = group.name
      add_path(group.name .. ':', root)
      add_lines(group.roots, root)
    end
  end

  self.view = agendaView:render()
  return self.view
end

---@private
---@param headline OrgHeadline
---@param metadata table<string, any>
---@return OrgAgendaLine
function OrgAgendaTodosType:_build_line(headline, metadata)
  local line = AgendaLine:new({
    headline = headline,
    line_hl_group = headline:is_clocked_in() and 'Visual' or nil,
    metadata = metadata,
  })

  local is_file_level = rawget(headline, 'is_file_level') == true
  local is_root = metadata.depth == 0
  add_prefix(line)
  if is_file_level and not is_root then
    line:add_token(AgendaLineToken:new({ content = '[FILE]', hl_group = '@org.agenda.category' }))
  end

  local todo, _, todo_type = headline:get_todo()
  if todo then
    line:add_token(AgendaLineToken:new({
      content = markers.initial(todo),
      hl_group = hl_map[todo] or hl_map[todo_type],
    }))
  end
  local priority = headline:get_priority()
  if priority and priority ~= '' then
    line:add_token(AgendaLineToken:new({
      content = ('[#%s]'):format(tostring(priority)),
      hl_group = hl_map.priority[priority].hl_group,
    }))
  end

  local title = metadata.file_label or headline:get_title()
  line:add_token(AgendaLineToken:new({
    content = title,
    hl_group = is_root and '@org.agenda.category' or is_file_level and '@org.agenda.file' or nil,
    add_markup_to_headline = (rawget(headline, '_data') == nil and not is_file_level) and headline or nil,
  }))

  if not is_file_level then
    for _, kind in ipairs(markers.for_headline(headline)) do
      line:add_token(AgendaLineToken:new({
        content = markers.source[kind],
        hl_group = markers.highlights[kind] or '@org.agenda.calendar.category',
      }))
    end
  end
  if not self.remove_tags then
    line:add_tags()
  end
  return line
end

---@return OrgAgendaLine[]
function OrgAgendaTodosType:get_lines()
  return self.view.lines
end

---@param row number
---@return OrgAgendaLine | nil
function OrgAgendaTodosType:get_line(row)
  return utils.find(self.view.lines, function(line)
    return line.line_nr == row
  end)
end

---@param agenda_line OrgAgendaLine
---@param headline OrgHeadline
function OrgAgendaTodosType:rerender_agenda_line(agenda_line, headline)
  local line = self:_build_line(headline, agenda_line.metadata)
  self.view:replace_line(agenda_line, line)
end

---@param file OrgFile
---@return OrgHeadline[]
function OrgAgendaTodosType:get_file_headlines(file)
  if self.todo_only then
    return file:get_unfinished_todo_entries()
  end

  return file:get_headlines()
end

---@class OrgAgendaOutlineNode
---@field parent? OrgHeadline
---@field category string
---@field key? string
---@field name? string

---@return OrgHeadline[] roots
---@return table<OrgHeadline, OrgHeadline[]> children
---@return table<OrgHeadline, OrgAgendaOutlineNode> outline
function OrgAgendaTodosType:_get_headlines()
  local items = {}
  local children = {}
  local outline = {}

  local function add(headline, parent)
    local node = { category = '', parent = parent }
    if self.grouping == 'category' then
      local name, category = names.entry(headline)
      node.name = name
      node.category = vim.fn.tolower(name)
      -- Equal basenames alone do not make two files part of one project.
      node.key = category and ('category:' .. node.category) or headline.file.filename
    elseif self.grouping == 'none' then
      parent = nil
    end
    outline[headline] = node
    while parent and outline[parent].key ~= node.key do
      parent = outline[parent].parent
    end
    local siblings = items
    if parent then
      siblings = children[parent] or {}
      children[parent] = siblings
    end
    headline.index = #siblings + 1
    table.insert(siblings, headline)
  end

  local function add_file_root(entry)
    if self:_file_headline_matches(entry) and self:_matches_filters(entry) then
      add(entry)
      -- A FILETAGS hit is a result in its own right. Only Directory uses it as a container.
      if self.grouping == 'directory' then
        return entry
      end
    end
  end

  local index = self.files.index
  local headlines = not self.requires_file_contents and index and index:get_all_headlines()
  if headlines and (#headlines > 0 or (self._file_headline_matches and index.data and next(index.data.files))) then
    local file_roots = {}
    if self._file_headline_matches then
      local IndexedFileHeadline = require('orgmode.files.indexed_file_headline')
      for filename, data in utils.sorted_pairs(index.data.files) do
        file_roots[filename] = add_file_root(IndexedFileHeadline:new(data, filename))
      end
    end

    local ancestors = {}
    local filename
    for _, headline in ipairs(headlines) do
      if headline._filename ~= filename then
        ancestors = {}
        filename = headline._filename
      end
      -- Even a hidden sibling ends the preceding visible subtree.
      local level = headline:get_level()
      while #ancestors > 0 and ancestors[#ancestors]:get_level() >= level do
        table.remove(ancestors)
      end
      if self:_index_headline_matches(headline) then
        add(headline, ancestors[#ancestors] or file_roots[filename])
        table.insert(ancestors, headline)
      end
    end
  else
    for _, file in ipairs(self.files:all()) do
      local ancestors = {}
      local file_root
      if self._file_headline_matches and not file:is_archive_file() then
        file_root = add_file_root(require('orgmode.files.file_headline'):new(file))
      end
      for _, headline in ipairs(self:get_file_headlines(file)) do
        if self:_matches_filters(headline) then
          -- Parsed query results are already filtered. Their section ranges
          -- identify the nearest visible ancestor even across skipped headings.
          local range = headline:get_range()
          while #ancestors > 0 and ancestors[#ancestors]:get_range().end_line < range.start_line do
            table.remove(ancestors)
          end
          add(headline, ancestors[#ancestors] or file_root)
          table.insert(ancestors, headline)
        end
      end
    end
  end

  -- Establish category and file order before sorting each set of visible
  -- siblings. A task's state must not move its entire file or category.
  if self.grouping ~= 'none' then
    self:_sort(items, self.sorting_strategy, outline)
  end
  return items, children, outline
end

---@param headline OrgHeadline|OrgIndexedHeadline
---@return boolean
function OrgAgendaTodosType:_index_headline_matches(headline)
  -- Skip archived check for file-level headlines
  if not rawget(headline, 'is_file_level') and headline:is_archived() then
    return false
  end

  -- Skip todo-only check for file-level headlines
  if self.todo_only and not rawget(headline, 'is_file_level') and not headline:is_todo() then
    return false
  end

  if not self:_headline_matches_type_filter(headline) then
    return false
  end
  return self:_matches_filters(headline)
end

---@param headline OrgHeadline|OrgIndexedHeadline
---@return boolean
function OrgAgendaTodosType:_headline_matches_type_filter(headline)
  return true
end

function OrgAgendaTodosType:_matches_filters(headline)
  for _, filter in ipairs(self.valid_filters) do
    if filter and not filter:matches(headline) then
      return false
    end
  end
  return true
end

---@private
---@param todos OrgHeadline[]
---@param strategies OrgAgendaSortingStrategy[]
---@param outline? table<OrgHeadline, OrgAgendaOutlineNode>
---@return OrgHeadline[]
function OrgAgendaTodosType:_sort(todos, strategies, outline)
  ---@param headline OrgHeadline
  local make_entry = function(headline)
    return {
      headline = headline,
      category = outline and outline[headline].category or '',
      index = headline.index,
      is_day_match = false,
    }
  end
  return SortingStrategy.sort(todos, strategies, make_entry)
end

return OrgAgendaTodosType
