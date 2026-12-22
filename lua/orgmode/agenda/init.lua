local Date = require('orgmode.objects.date')
local utils = require('orgmode.utils')
local config = require('orgmode.config')
local colors = require('orgmode.colors')
local Calendar = require('orgmode.objects.calendar')
local AgendaFilter = require('orgmode.agenda.filter')
local folds = require('orgmode.agenda.folds')
local Menu = require('orgmode.ui.menu')
local Promise = require('orgmode.utils.promise')
local AgendaTypes = require('orgmode.agenda.types')
local Input = require('orgmode.ui.input')
local OrgHyperlink = require('orgmode.org.links.hyperlink')

---@class OrgAgenda
---@field highlights table[]
---@field views OrgAgendaViewType[]
---@field filters OrgAgendaFilter
---@field private _folds? table
---@field files OrgFiles
---@field highlighter OrgHighlighter
---@field links OrgLinks
local Agenda = {}

---@param opts? { highlighter: OrgHighlighter, files: OrgFiles, links: OrgLinks }
---@return OrgAgenda
function Agenda:new(opts)
  opts = opts or {}
  local data = {
    filters = AgendaFilter:new(),
    views = {},
    content = {},
    highlights = {},
    files = opts.files,
    highlighter = opts.highlighter,
    links = opts.links,
  }
  setmetatable(data, self)
  self.__index = self
  return data
end

---@param type OrgAgendaTypes
---@param opts? table
function Agenda:open_view(type, opts)
  self.filters:reset()
  local view_opts = vim.tbl_extend('force', opts or {}, {
    files = self.files,
    agenda_filter = self.filters,
    highlighter = self.highlighter,
  })

  local view = AgendaTypes[type]:new(view_opts)
  if not view then
    return
  end
  self.views = { view }
  return self:prepare_and_render()
end

function Agenda:prepare_and_render()
  return Promise.map(function(view)
    return view:prepare()
  end, self.views):next(function(views)
    local valid_views = vim.tbl_filter(function(view)
      return view ~= false
    end, views)

    -- Some of the views returned false, abort render
    if #valid_views ~= #self.views then
      return
    end

    self.views = views
    return self:render()
  end)
end

function Agenda:render()
  local line = vim.fn.line('.')
  local bufnr, win, fold_state = self:_open_window()
  for i, view in ipairs(self.views) do
    view:render(bufnr, line)
    if #self.views > 1 and i < #self.views and #view:get_lines() > 0 then
      colors.add_hr(bufnr, vim.api.nvim_buf_line_count(bufnr), config.org_agenda_block_separator)
    end
  end
  vim.bo[bufnr].modifiable = false
  self._folds = folds.apply(win, self.views, self.filters.value, fold_state)
end

function Agenda:agenda(opts)
  return self:open_view('agenda', opts)
end

-- TODO: Introduce searching ALL/DONE
function Agenda:todos(opts)
  return self:open_view('todo', opts)
end

function Agenda:dones(opts)
  return self:open_view('done', vim.tbl_extend('force', opts or {}, {
    todo_type = 'DONE',
    exclude_categories = { 'weekly', 'daily' },
    filter_header = 'Global list of DONE items (exclude: weekly, daily)',
  }))
end

function Agenda:waitings(opts)
  return self:open_view('waiting', vim.tbl_extend('force', opts or {}, {
    todo_keyword = 'WAITING',
    filter_header = 'Global list of WAITING items',
  }))
end

function Agenda:watchs(opts)
  return self:open_view('watch', vim.tbl_extend('force', opts or {}, {
    todo_keyword = 'WATCH',
    filter_header = 'Global list of WATCH items',
  }))
end

function Agenda:cancelleds(opts)
  return self:open_view('cancelled', vim.tbl_extend('force', opts or {}, {
    todo_keyword = 'CANCELLED',
    filter_header = 'Global list of CANCELLED items',
  }))
end

function Agenda:search()
  return self:open_view('search')
end

function Agenda:tags(opts)
  return self:open_view('tags', opts)
end

function Agenda:tags_todo(opts)
  return self:open_view('tags_todo', opts)
end

function Agenda:_build_custom_commands()
  if not config.org_agenda_custom_commands then
    return {}
  end
  local custom_commands = {}
  ---@param opts OrgAgendaCustomCommandType
  local get_type_opts = function(opts, id)
    local opts_by_type = {
      agenda = {
        span = opts.org_agenda_span,
        start_day = opts.org_agenda_start_day,
        start_on_weekday = opts.org_agenda_start_on_weekday,
      },
      tags = {
        match_query = opts.match,
        todo_ignore_scheduled = opts.org_agenda_todo_ignore_scheduled,
        todo_ignore_deadlines = opts.org_agenda_todo_ignore_deadlines,
      },
      tags_todo = {
        match_query = opts.match,
        todo_ignore_scheduled = opts.org_agenda_todo_ignore_scheduled,
        todo_ignore_deadlines = opts.org_agenda_todo_ignore_deadlines,
      },
    }

    if not opts_by_type[opts.type] then
      return
    end

    opts_by_type[opts.type].sorting_strategy = opts.org_agenda_sorting_strategy
    opts_by_type[opts.type].agenda_filter = self.filters
    opts_by_type[opts.type].files = self.files
    opts_by_type[opts.type].header = opts.org_agenda_overriding_header
    opts_by_type[opts.type].agenda_files = opts.org_agenda_files
    opts_by_type[opts.type].tag_filter = opts.org_agenda_tag_filter_preset
    opts_by_type[opts.type].category_filter = opts.org_agenda_category_filter_preset
    opts_by_type[opts.type].highlighter = self.highlighter
    opts_by_type[opts.type].remove_tags = opts.org_agenda_remove_tags
    opts_by_type[opts.type].id = id

    return opts_by_type[opts.type]
  end
  for shortcut, command in utils.sorted_pairs(config.org_agenda_custom_commands) do
    table.insert(custom_commands, {
      label = command.description or '',
      key = shortcut,
      action = function()
        local views = {}
        for i, agenda_type in ipairs(command.types) do
          local opts = get_type_opts(agenda_type, ('%s_%s_%d'):format(shortcut, agenda_type.type, i))
          if not opts then
            utils.echo_error('Invalid custom agenda command type ' .. agenda_type.type)
            break
          end
          table.insert(views, AgendaTypes[agenda_type.type]:new(opts))
        end
        self.views = views
        return self:prepare_and_render():next(function()
          if #self.views > 1 then
            vim.fn.cursor({ 1, 0 })
          end
        end)
      end,
    })
  end
  return custom_commands
end

---@private
---@return OrgMenu
function Agenda:_build_menu()
  local menu = Menu:new({
    title = 'Press key for an agenda command',
    prompt = 'Press key for an agenda command',
  })

  for _, command in ipairs(require('orgmode.agenda.commands')) do
    menu:add_option({
      key = command.key,
      label = command.label,
      action = function()
        return self:open_view(command.view, command.opts)
      end,
    })
  end

  return menu
end

---@private
---@return number buffer number
---@return number window ID
---@return table? fold state for a refresh
function Agenda:_open_window()
  -- if an agenda window is already open, return it
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    local buf = vim.api.nvim_win_get_buf(win)
    local ft = vim.api.nvim_get_option_value('filetype', {
      buf = buf,
    })
    if ft == 'orgagenda' then
      local fold_state = folds.save(win, self._folds, self.views, self.filters.value)
      vim.bo[buf].modifiable = true
      colors.apply_highlights({}, true, buf)
      vim.api.nvim_buf_set_lines(buf, 0, -1, true, {})
      return buf, win, fold_state
    end
  end

  utils.open_window('orgagenda', config.org_agenda_min_height, config.win_split_mode, config.win_border)

  vim.cmd([[setf orgagenda]])
  vim.cmd([[setlocal buftype=nofile bufhidden=wipe nobuflisted nolist noswapfile nowrap nospell]])
  config:setup_mappings('agenda', vim.api.nvim_get_current_buf())
  return vim.fn.bufnr(), vim.api.nvim_get_current_win()
end

---@param key string
function Agenda:open_by_key(key)
  local menu = self:_build_menu()
  local item = menu:get_entry_by_key(key)
  if not item then
    item = utils.find(self:_build_custom_commands(), function(command)
      return command.key == key
    end)
  end
  if not item then
    return utils.echo_error('No agenda view with key ' .. key)
  end
  return item.action()
end

function Agenda:prompt()
  local menu = self:_build_menu()
  return menu:open()
end

function Agenda:reset()
  return self:_call_view_and_render('reset')
end

---@param source? string
function Agenda:redo(source, preserve_cursor_pos)
  self:_call_all_views('redo')
  local save_view = preserve_cursor_pos and vim.fn.winsaveview()
  return self.files
    :load(true)
    :next(function()
      if source == 'mapping' then
        return self:_call_view_async('redraw')
      end
      return true
    end)
    :next(function()
      self:render()
      if save_view then
        vim.fn.winrestview(save_view)
      end
    end)
end

function Agenda:advance_span(direction)
  return self:_call_view_and_render('advance_span', direction, vim.v.count1)
end

function Agenda:change_span(span)
  return self:_call_view_and_render('change_span', span)
end

function Agenda:toggle_deadline_warnings()
  return self:_call_view_and_render('toggle_deadline_warnings')
end

function Agenda:cycle_repeats()
  return self:_call_view_and_render('cycle_repeats')
end

function Agenda:cycle_calendar_mode()
  return self:_call_view_and_render('cycle_calendar_mode')
end

function Agenda:open_day(day)
  return self:open_view('agenda', {
    span = 'day',
    from = day,
  })
end

function Agenda:goto_date()
  local views = {}
  for _, view in ipairs(self.views) do
    ---@diagnostic disable-next-line: undefined-field
    if view.goto_date and view.view:is_in_range() then
      table.insert(views, view)
    end
  end

  if #views == 0 then
    return utils.echo_error('No available views to jump to date.')
  end

  return Calendar.new({ date = Date.now(), title = 'Go to agenda date' }):open():next(function(date)
    if not date then
      return nil
    end
    for _, view in ipairs(views) do
      view:goto_date(date)
    end
    return self:render()
  end)
end

function Agenda:switch_to_item()
  local filename, line = self:_get_jump_target()
  if filename then
    utils.goto_file_line(filename, line)
  end
end

function Agenda:change_todo_state()
  local _, _, view = self:_get_headline()
  return self:_remote_edit({
    action = 'org_mappings.todo_next_state',
    redo = view and (view.group_by_parent or (view.calendar_mode and view.calendar_mode ~= 'Plan')),
    update_in_place = true,
  })
end

function Agenda:clock_in()
  return self:_remote_edit({
    action = 'clock.org_clock_in',
    redo = true,
  })
end

function Agenda:add_note()
  return self:_remote_edit({
    action = 'org_mappings.add_note',
    redo = true,
  })
end

function Agenda:refile()
  return self:_remote_edit({
    action = 'capture.refile_headline_to_destination',
    redo = true,
  })
end

function Agenda:preview_item()
  local headline = self:get_headline_at_cursor()
  if not headline or rawget(headline, 'is_file_level') then
    return
  end

  local lines = headline:get_lines()
  local offset = 4
  local width = lines[1]:len() + offset

  vim.tbl_map(function(line)
    width = math.max(width, line:len() + offset)
  end, lines)

  local win_opts = vim.tbl_deep_extend('force', {
    width = width,
  }, config.ui.agenda.preview_window or {})

  local buf = vim.lsp.util.open_floating_preview(lines, '', win_opts)
  vim.api.nvim_set_option_value('filetype', 'org', { buf = buf })
end

function Agenda:clock_out()
  return self:_remote_edit({
    action = 'clock.org_clock_out',
    redo = true,
    getter = function()
      local last_clocked = self.files:get_clocked_headline()
      if last_clocked and last_clocked:is_clocked_in() then
        return last_clocked
      end
    end,
  })
end

function Agenda:clock_cancel()
  return self:_remote_edit({
    action = 'clock.org_clock_cancel',
    redo = true,
    getter = function()
      local last_clocked = self.files:get_clocked_headline()
      if last_clocked and last_clocked:is_clocked_in() then
        return last_clocked
      end
    end,
  })
end

function Agenda:set_effort()
  return self:_remote_edit({ action = 'clock.org_set_effort' })
end

function Agenda:set_priority()
  return self:_remote_edit({
    action = 'org_mappings.set_priority',
    update_in_place = true,
  })
end

function Agenda:priority_up()
  return self:_remote_edit({
    action = 'org_mappings.priority_up',
    update_in_place = true,
  })
end

function Agenda:priority_down()
  return self:_remote_edit({
    action = 'org_mappings.priority_down',
    update_in_place = true,
  })
end

function Agenda:archive()
  return self:_remote_edit({
    action = 'org_mappings.archive',
    redo = true,
  })
end

function Agenda:toggle_archive_tag()
  return self:_remote_edit({
    action = 'org_mappings.toggle_archive_tag',
    update_in_place = true,
  })
end

function Agenda:set_tags()
  return self:_remote_edit({
    action = 'org_mappings.set_tags',
    update_in_place = true,
  })
end

function Agenda:set_deadline()
  return self:_remote_edit({
    action = 'org_mappings.org_deadline',
    redo = true,
  })
end

function Agenda:set_schedule()
  return self:_remote_edit({
    action = 'org_mappings.org_schedule',
    redo = true,
  })
end

function Agenda:toggle_clock_report()
  self:_call_view('toggle_clock_report')
  return self:redo('agenda', true)
end

---@private
---@return OrgHeadline | nil, OrgAgendaLine | nil, OrgAgendaViewType | nil
function Agenda:_get_headline()
  local line = vim.fn.line('.')
  for _, view in ipairs(self.views) do
    local agenda_line = view:get_line(line)
    if agenda_line then
      return agenda_line.headline, agenda_line, view
    end
  end
end

function Agenda:_get_jump_target()
  local headline, line = self:_get_headline()
  if headline then
    return headline.file.filename, headline:get_range().start_line
  end
  if line and line.metadata.filename then
    return line.metadata.filename, 1
  end
end

function Agenda:goto_item()
  local filename, line = self:_get_jump_target()
  if not filename then
    return
  end
  local target_window = nil
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    local ft = vim.api.nvim_get_option_value('filetype', {
      buf = vim.api.nvim_win_get_buf(win),
    })
    if ft == 'org' then
      target_window = win
    end
  end

  if not target_window then
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
      local buf = vim.api.nvim_win_get_buf(win)
      local ft = vim.api.nvim_get_option_value('filetype', { buf = buf })
      local modifiable = vim.api.nvim_get_option_value('modifiable', { buf = buf })
      if ft == '' and modifiable then
        target_window = win
      end
    end
  end

  if target_window then
    vim.cmd(vim.fn.win_id2win(target_window) .. 'wincmd w')
  else
    vim.cmd([[aboveleft split]])
  end

  utils.goto_file_line(filename, line)
end

local next_grouping = { category = 'directory', directory = 'none', none = 'category' }

-- Use source locations to keep the selection across a re-render. Indexed
-- headlines already have a line number, so this doesn't load their files.
local function source_line(headline)
  if rawget(headline, 'is_file_level') then
    return 0
  end
  local data = rawget(headline, '_data')
  return data and data.line or headline.headline:start() + 1
end

function Agenda:cycle_grouping()
  local headline, _, view = self:_get_headline()
  if not view or not view.grouping then
    return
  end
  local filename = headline and headline.file.filename
  local row = headline and source_line(headline)
  view.grouping = next_grouping[view.grouping]
  self._folds = nil
  self:render()

  local target = view.view.start_line
  if headline then
    for _, line in ipairs(view:get_lines()) do
      local item = line.headline
      if item and (rawget(item, '_filename') or item.file.filename) == filename and source_line(item) == row then
        target = line.line_nr
        break
      end
    end
  end
  vim.api.nvim_win_set_cursor(0, { target, 0 })
end

function Agenda:toggle_tags()
  local _, _, view = self:_get_headline()
  if not view then
    return
  end
  local position = vim.fn.winsaveview()
  view.remove_tags = not view.remove_tags
  self:render()
  vim.fn.winrestview(position)
end

function Agenda:filter()
  self.filters:parse_available_filters(self.views)
  local prompt = 'Filter [name, ~"regex", prop="value", prop~"regex", /title/, +AND |OR -NOT]: '
  return Input.open(prompt, self.filters.value, function(arg_lead)
    return self.filters:get_completion_list(arg_lead)
  end):next(function(value)
    if not value or value == self.filters.value then
      return false
    end
    local ok, err = pcall(self.filters.parse, self.filters, value)
    if not ok then
      utils.echo_error(tostring(err))
      return false
    end
    return self:redo('filter', true)
  end)
end

---@param opts table
function Agenda:_remote_edit(opts)
  opts = opts or {}
  local action = opts.action
  if not action then
    return
  end
  local getter = opts.getter
    or function()
      local headline, agenda_line, view = self:_get_headline()
      if not headline then
        return
      end
      return headline, agenda_line, view
    end
  local headline, agenda_line, view = getter()
  if not headline or rawget(headline, 'is_file_level') then
    return
  end
  local old_range = headline:get_range()

  local update = headline.file:update(function(_)
    vim.fn.cursor({ headline:get_range().start_line, 1 })
    return Promise.resolve(require('orgmode').action(action)):next(function()
      return self.files:get_closest_headline_or_nil()
    end)
  end)

  update:next(function(updated_headline)
    ---@cast updated_headline OrgHeadline
    -- Rebuild index from buffer so redo shows current state
    if self.files.index and updated_headline then
      local bufnr = updated_headline.file:bufnr()
      if bufnr > 0 then
        local buf_lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
        self.files.index:rebuild_file(updated_headline.file.filename, buf_lines)
      end
    end
    if opts.redo then
      return self:redo('remote_edit', true)
    end
    if not opts.update_in_place or not updated_headline then
      return
    end
    local line_range_same = updated_headline:get_range():is_same_line_range(old_range)

    local update_item_inline = function()
      if not agenda_line or not view then
        return
      end
      return view:rerender_agenda_line(agenda_line, updated_headline)
    end

    if line_range_same then
      return update_item_inline()
    end

    return self:redo('remote_edit', true)
  end)
end

---@return OrgHeadline | nil
function Agenda:get_headline_at_cursor()
  local line_nr = vim.fn.line('.')

  for _, view in ipairs(self.views) do
    local agenda_line = view:get_line(line_nr)
    if agenda_line and agenda_line.headline then
      return agenda_line.headline
    end
  end
end

function Agenda:open_at_point(key)
  local link = OrgHyperlink.from_line_at_cursor()

  if link then
    local headline = self:get_headline_at_cursor()
    local source = headline and (rawget(headline, '_filename') or headline.file.filename)
    self.links:follow(link.url:to_string(), source)
    return true
  end

  if key ~= 'gf' then
    utils.echo_error('No link found under cursor')
  end
  return false
end

function Agenda:quit()
  vim.api.nvim_win_close(0, true)
end

function Agenda:_call_view(method, ...)
  local executed = false
  for _, view in ipairs(self.views) do
    if view[method] and view.view:is_in_range() then
      view[method](view, ...)
      executed = true
    end
  end

  return executed
end

function Agenda:_call_view_async(method, ...)
  local args = { ... }
  return Promise.map(function(view)
    if view[method] and view.view:is_in_range() then
      return view[method](view, unpack(args))
    end
  end, self.views):next(function(views)
    for _, view in ipairs(views) do
      if view then
        return true
      end
    end
    return false
  end)
end

function Agenda:_call_all_views(method, ...)
  local executed = false
  for _, view in ipairs(self.views) do
    if view[method] then
      view[method](view, ...)
      executed = true
    end
  end

  return executed
end

function Agenda:_call_view_and_render(method, ...)
  local executed = self:_call_view(method, ...)
  if executed then
    return self:render()
  end
end

return Agenda
