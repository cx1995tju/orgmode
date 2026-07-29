local utils = require('orgmode.utils')
local fs = require('orgmode.utils.fs')
local config = require('orgmode.config')
local pdf_notes = require('orgmode.pdf_notes')
local Templates = require('orgmode.capture.templates')
local Template = require('orgmode.capture.template')
local Menu = require('orgmode.ui.menu')
local Range = require('orgmode.files.elements.range')
local CaptureWindow = require('orgmode.capture.window')
local Date = require('orgmode.objects.date')
local Datetree = require('orgmode.capture.template.datetree')
local Input = require('orgmode.ui.input')
local Promise = require('orgmode.utils.promise')

---@alias OrgOnCaptureClose fun(capture:OrgCapture, opts:OrgProcessCaptureOpts)
---@alias OrgOnCaptureCancel fun(capture:OrgCapture)

---@class OrgCapture
---@field templates OrgCaptureTemplates
---@field closing_note OrgCaptureWindow
---@field files OrgFiles
---@field on_pre_refile OrgOnCaptureClose
---@field on_post_refile OrgOnCaptureClose
---@field on_cancel_refile OrgOnCaptureCancel
---@field private _windows table<number, OrgCaptureWindow>
local Capture = {}
Capture.__index = Capture

---@param opts { files: OrgFiles, templates?: OrgCaptureTemplates, on_pre_refile?: OrgOnCaptureClose, on_post_refile?: OrgOnCaptureClose, on_cancel_refile?: OrgOnCaptureCancel }
function Capture:new(opts)
  local this = setmetatable({}, self)
  this.files = opts.files
  this.on_pre_refile = opts.on_pre_refile
  this.on_post_refile = opts.on_post_refile
  this.on_cancel_refile = opts.on_cancel_refile
  this.templates = opts.templates or Templates:new()
  this.closing_note = this:_setup_closing_note()
  this._windows = {}
  return this
end

function Capture:prompt()
  self:_create_prompt(self.templates:get_list())
end

---@private
function Capture:setup_mappings()
  local maps = config:get_mappings('capture', vim.api.nvim_get_current_buf())
  if not maps then
    return
  end
  local capture_map = maps.org_capture_finalize
  capture_map.map_entry
    :with_handler(function()
      return self:refile()
    end)
    :attach(capture_map.default_map, capture_map.user_map, capture_map.opts)

  local refile_map = maps.org_capture_refile
  refile_map.map_entry
    :with_handler(function()
      return self:refile_to_destination()
    end)
    :attach(refile_map.default_map, refile_map.user_map, refile_map.opts)

  local kill_map = maps.org_capture_kill
  kill_map.map_entry
    :with_handler(function()
      return self:kill(true)
    end)
    :attach(kill_map.default_map, kill_map.user_map, kill_map.opts)
end

---@param template OrgCaptureTemplate
---@return OrgPromise<OrgCaptureWindow>
function Capture:open_template(template)
  local window = CaptureWindow:new({
    template = template,
    on_open = function(capture_window)
      self._windows[capture_window.id] = capture_window
      return self:setup_mappings()
    end,
    on_close = function(capture_window)
      return self:on_refile_close(capture_window)
    end,
  })

  return window:open()
end

---@param shortcut string
function Capture:open_template_by_shortcut(shortcut)
  local template = self.templates:get_list()[shortcut]
  if not template then
    return utils.echo_error('No capture template with shortcut ' .. shortcut)
  end
  return self:open_template(template)
end

---@param capture_window OrgCaptureWindow
function Capture:on_refile_close(capture_window)
  local opts = self:_get_refile_vars(capture_window)
  if not opts then
    return
  end
  if capture_window:is_modified() then
    local choice =
      vim.fn.confirm(string.format('Do you want to refile this to %s?', opts.destination_file.filename), '&Yes\n&No')
    vim.cmd([[redraw!]])
    if choice ~= 1 then
      if self.on_cancel_refile then
        self.on_cancel_refile(self)
      end
      return utils.echo_info('Canceled.')
    end
  end

  vim.schedule(function()
    self:_refile_from_capture_buffer(opts)
  end)
end

---Triggered when refiling from capture buffer
function Capture:refile()
  local capture_window = self._windows[vim.b.org_capture_window_id]
  local opts = self:_get_refile_vars(capture_window)
  if not opts then
    return
  end

  self:_refile_from_capture_buffer(opts)
end

---Refile to destination from capture buffer
function Capture:refile_to_destination()
  local source_file = self.files:get_current_file()
  local source_headline = source_file:get_headlines()[1]
  local capture_window = self._windows[vim.b.org_capture_window_id]
  return self:get_destination():next(function(destination)
    if not destination then
      return false
    end
    return self:_refile_from_capture_buffer({
      template = capture_window.template,
      capture_window = capture_window,
      source_file = source_file,
      source_headline = source_headline,
      destination_file = destination.file,
      destination_headline = destination.headline,
    })
  end)
end

---Triggered from org file when we want to refile headline
function Capture:refile_headline_to_destination()
  return self:_refile_from_org_file({
    source_headline = self.files:get_closest_headline(),
  })
end

---@private
---@param opts OrgProcessCaptureOpts
function Capture:_refile_from_capture_buffer(opts)
  if self.on_pre_refile then
    self.on_pre_refile(self, opts)
  end
  local target_level = 0
  local target_line = -1
  local destination_file = opts.destination_file
  local destination_headline = opts.destination_headline

  if destination_headline then
    target_line = destination_headline:get_range().end_line
  end

  if opts.template.datetree then
    destination_headline, target_line = Datetree:new({ files = self.files }):create(opts.template)
  end

  if destination_headline then
    target_level = destination_headline:get_level()
  end

  local lines = opts.source_file.lines

  if opts.source_headline then
    lines = opts.source_headline:get_lines()
    if destination_headline or opts.source_headline:get_level() > 1 then
      lines = self:_adapt_headline_level(opts.source_headline, target_level, false)
    end
  end

  lines = opts.template:apply_properties_to_lines(lines)

  destination_file:update_sync(function(file)
    if not destination_headline and opts.template.regexp then
      local line = vim.fn.search(opts.template.regexp, 'ncw')
      if line > 0 then
        return vim.api.nvim_buf_set_lines(file:bufnr(), line, line, false, lines)
      end
    end

    -- A template may pin the exact insertion line via `target_line_fn` (the
    -- PDF-note capture uses this to keep headlines ordered by page). Unlike the
    -- default range below, this splices in a standalone section with blank-line
    -- separation rather than refiling into an existing headline.
    if not destination_headline and opts.template.target_line_fn then
      local line = opts.template.target_line_fn(file)
      if line then
        self:_insert_headline_at_line(file:bufnr(), line, lines)
        return
      end
    end

    local range = self:_get_destination_range_without_empty_lines(Range.from_line(target_line))
    vim.api.nvim_buf_set_lines(file:bufnr(), range.start_line, range.end_line, false, lines)
  end)

  if self.on_post_refile then
    self.on_post_refile(self, opts)
  end
  self:kill(false, opts.capture_window.id)
  return true
end

---Refile a headline from a regular org file (non-capture)
---@private
---@param opts OrgProcessRefileOpts
---@return OrgPromise<number>
function Capture:_refile_from_org_file(opts)
  local source_headline = opts.source_headline
  local source_file = source_headline.file
  local destination_file = opts.destination_file
  local destination_headline = opts.destination_headline

  return Promise.resolve()
    :next(function()
      if not opts.destination_file then
        return self:get_destination():next(function(destination)
          if not destination then
            return false
          end
          destination_file = destination.file
          destination_headline = destination.headline
          return destination
        end)
      end
    end)
    :next(function()
      if not destination_file then
        return false
      end

      local is_same_file = source_file.filename == destination_file.filename

      local target_level = 0
      local target_line = -1

      if destination_headline then
        target_level = destination_headline:get_level()
        target_line = destination_headline:get_range().end_line
      end

      local lines = source_headline:get_lines()

      if destination_headline or source_headline:get_level() > 1 then
        lines = self:_adapt_headline_level(source_headline, target_level, is_same_file)
      end

      destination_file:update_sync(function()
        if is_same_file then
          local item_range = source_headline:get_range()
          return vim.cmd(
            string.format('silent! %d,%d move %s', item_range.start_line, item_range.end_line, target_line)
          )
        end

        local range = self:_get_destination_range_without_empty_lines(Range.from_line(target_line))
        target_line = range.start_line
        vim.api.nvim_buf_set_lines(0, range.start_line, range.end_line, false, lines)
      end)

      if not is_same_file and source_file.filename == utils.current_file_path() then
        local item_range = source_headline:get_range()
        vim.api.nvim_buf_set_lines(0, item_range.start_line - 1, item_range.end_line, false, {})
      end

      utils.echo_info(opts.message or ('Wrote %s'):format(destination_file.filename))
      return target_line + 1
    end)
end

---@param headline OrgHeadline
function Capture:refile_file_headline_to_archive(headline)
  local file = headline.file

  if file:is_archive_file() then
    return utils.echo_warning('This file is already an archive file.')
  end

  local archive_location = file:get_archive_file_location()
  if not archive_location then
    return
  end

  local archive_directory = vim.fn.fnamemodify(archive_location, ':p:h')
  if vim.fn.isdirectory(archive_directory) == 0 then
    vim.fn.mkdir(archive_directory, 'p')
  end
  if not vim.uv.fs_stat(archive_location) then
    vim.fn.writefile({}, archive_location)
  end

  local destination_file = self.files:get(archive_location)
  local todo_state = headline:get_todo()
  local headline_category = headline:get_category()
  local outline_path = headline:get_outline_path()

  return self
    :_refile_from_org_file({
      source_headline = headline,
      destination_file = destination_file,
      message = ('Archived to %s'):format(destination_file.filename),
    })
    :next(function(target_line)
      destination_file = self.files:get(archive_location)
      return destination_file:update(function(archive_file)
        local archived_headline = archive_file:get_closest_headline({ target_line, 0 })
        archived_headline:set_property('ARCHIVE_TIME', Date.now():to_string())
        archived_headline:set_property('ARCHIVE_FILE', file.filename)
        if outline_path ~= '' then
          archived_headline:set_property('ARCHIVE_OLPATH', outline_path)
        end
        archived_headline:set_property('ARCHIVE_CATEGORY', headline_category)
        archived_headline:set_property('ARCHIVE_TODO', todo_state or '')
      end)
    end)
end

---@param item OrgHeadline
---@param target_level integer
---@param is_same_file boolean
function Capture:_adapt_headline_level(item, target_level, is_same_file)
  -- Refiling in same file just moves the lines from one position
  -- to another,so we need to apply demote instantly
  local level = item:get_level()
  if target_level == 0 then
    return item:promote(level - 1, true, not is_same_file)
  end
  if level <= target_level then
    return item:demote(target_level - level + 1, true, not is_same_file)
  end
  return item:promote(level - target_level - 1, true, not is_same_file)
end

--- Modify provided range to overwrite empty lines in the destination range
--- Example destination file:
--- ------------
--- * Headline 1
---
---
--- * Headline 2
--- ------------
--- Refiling "Headline 3" to "Headline 1" will remove empty line and we get this:
--- ------------
--- * Headline 1
--- ** Headline 3
--- * Headline 2
--- ------------
function Capture:_get_destination_range_without_empty_lines(range)
  local line_count = vim.api.nvim_buf_line_count(0)

  local end_line = range.end_line
  if end_line < 0 then
    end_line = end_line + line_count + 1
  end

  local start_line = end_line - 1

  local is_line_empty = function(row)
    local line = vim.api.nvim_buf_get_lines(0, row, row + 1, true)[1]
    line = vim.trim(line)
    return #line == 0
  end

  while start_line >= 0 and is_line_empty(start_line) do
    start_line = start_line - 1
  end
  start_line = start_line + 1

  while end_line < line_count and is_line_empty(end_line) do
    end_line = end_line + 1
  end

  range.start_line = start_line
  range.end_line = end_line
  return range
end

---Insert `lines` (a headline section) into `bufnr` before 1-indexed `line`,
---keeping exactly one blank line of separation from whatever surrounds it — the
---previous section or file header above, the next headline below. Pass
---`line_count + 1` to append at the end of the file. Used by capture templates
---that pin an insertion line via `target_line_fn` (e.g. page-ordered PDF notes),
---where we want a standalone section rather than a refile-into-headline.
---@private
---@param bufnr integer
---@param line number  1-indexed; the new headline is inserted before this line (line_count + 1 to append)
---@param lines string[]  the headline section to insert
function Capture:_insert_headline_at_line(bufnr, line, lines)
  -- Strip leading/trailing blank lines from the incoming block — we emit the
  -- separators ourselves so we end up with exactly one on each side, regardless
  -- of what the capture template trailed with (e.g. the PDF-note `%?` hole).
  local block = {}
  local first, last = 1, #lines
  while first <= last and vim.trim(lines[first]) == '' do
    first = first + 1
  end
  while last >= first and vim.trim(lines[last]) == '' do
    last = last - 1
  end
  for i = first, last do
    block[#block + 1] = lines[i]
  end

  local count = vim.api.nvim_buf_line_count(bufnr)
  -- 0-indexed row of the headline we insert before (clamped to `count` for append).
  local row = math.max(0, math.min(line - 1, count))

  -- Absorb the run of blank lines immediately above `row` so the separator we
  -- emit replaces them instead of stacking on top.
  local gap_top = row
  while gap_top > 0 do
    local above = vim.api.nvim_buf_get_lines(bufnr, gap_top - 1, gap_top, true)[1] or ''
    if vim.trim(above) ~= '' then
      break
    end
    gap_top = gap_top - 1
  end

  local has_prev = gap_top > 0
  local has_next = row < count
    and vim.trim(vim.api.nvim_buf_get_lines(bufnr, row, row + 1, true)[1] or '') ~= ''

  local replacement = {}
  if has_prev then
    replacement[#replacement + 1] = ''
  end
  for _, l in ipairs(block) do
    replacement[#replacement + 1] = l
  end
  if has_next then
    replacement[#replacement + 1] = ''
  end

  -- Replace the blank gap [gap_top, row) with the separator-wrapped block.
  vim.api.nvim_buf_set_lines(bufnr, gap_top, row, false, replacement)
end

--- Prompt for file (and headline) where to refile to
--- @return OrgPromise<{ file: OrgFile, headline?: OrgHeadline}>
function Capture:get_destination()
  local valid_destinations = self:_get_autocompletion_files()

  return Input.open('Enter destination: ', '', function(arg_lead)
    return self:autocomplete_refile(arg_lead, valid_destinations)
  end):next(function(destination)
    if not destination then
      return false
    end

    local path = destination:match('^.*%.org/?')
    local headline_title = path and destination:sub(#path + 1) or ''

    if not vim.endswith(path, '/') then
      path = path .. '/'
    end

    if not valid_destinations[path] then
      utils.echo_error(
        ('"%s" is not a is not a file specified in the "org_agenda_files" setting. Refiling cancelled.'):format(path)
      )
      return false
    end

    local destination_file = valid_destinations[path]
    local result = {
      file = destination_file,
    }

    if not headline_title or vim.trim(headline_title) == '' then
      return result
    end

    local headlines = vim.tbl_filter(function(item)
      local pattern = '^' .. vim.pesc(headline_title:lower()) .. '$'
      return item:get_title():lower():match(pattern)
    end, destination_file:get_opened_unfinished_headlines())

    if not headlines[1] then
      utils.echo_error(
        ("'%s' is not a valid headline in '%s'. Refiling cancelled."):format(headline_title, destination_file.filename)
      )
      return {}
    end

    return {
      file = destination_file,
      headline = headlines[1],
    }
  end)
end

---@param arg_lead string
---@param files table<string, OrgFile>
---@return string[]
function Capture:autocomplete_refile(arg_lead, files)
  if not arg_lead or #arg_lead == 0 then
    return vim.tbl_keys(files)
  end

  local filename = arg_lead:match('^.*%.org/')

  local selected_file = filename and files[filename]

  if not selected_file then
    return vim.fn.matchfuzzy(vim.tbl_keys(files), filename or arg_lead)
  end

  local headlines = selected_file:get_opened_unfinished_headlines()
  local result = vim.tbl_map(function(headline)
    return string.format('%s%s', filename, headline:get_title())
  end, headlines)

  return vim.tbl_filter(function(item)
    return item:match(string.format('^%s', vim.pesc(arg_lead)))
  end, result)
end

function Capture:build_note_capture(title)
  return CaptureWindow:new({
    template = Template:new({
      template = '# ' .. title .. '\n\n%?',
    }),
    on_finish = function(content)
      local result = {}

      -- Remove lines from the beginning that are empty or comments
      -- until we find a non-empty line
      local trim_obsolete = true

      for _, line in ipairs(content) do
        local is_non_empty_line = not line:match('^%s*#%s') and vim.trim(line) ~= ''

        if trim_obsolete and is_non_empty_line then
          trim_obsolete = false
        end

        if not trim_obsolete then
          table.insert(result, line)
        end
      end

      if #result == 0 then
        return nil
      end

      local has_non_empty_line = vim.tbl_filter(function(line)
        return vim.trim(line) ~= ''
      end, result)

      if has_non_empty_line then
        return result
      end

      return nil
    end,
    on_open = function(capture_window)
      local maps = config:get_mappings('note', vim.api.nvim_get_current_buf())
      if not maps then
        return
      end
      local finalize_map = maps.org_note_finalize
      finalize_map.map_entry
        :with_handler(function()
          return capture_window:finish()
        end)
        :attach(finalize_map.default_map, finalize_map.user_map, finalize_map.opts)

      local kill_map = maps.org_note_kill
      kill_map.map_entry
        :with_handler(function()
          return capture_window:kill()
        end)
        :attach(kill_map.default_map, kill_map.user_map, kill_map.opts)
    end,
    on_close = function(capture_window)
      local is_modified = vim.bo.modified

      if is_modified then
        local choice = vim.fn.confirm('Do you want to capture this note?', '&Yes\n&No')
        vim.cmd([[redraw!]])
        if choice ~= 1 then
          return utils.echo_info('Canceled.')
        end
      end

      capture_window:finish()
    end,
  })
end

---@param from_mapping? boolean
---@param window_id? number
function Capture:kill(from_mapping, window_id)
  local window = self._windows[window_id or vim.b.org_capture_window_id]
  if window then
    if from_mapping and self.on_cancel_refile then
      self.on_cancel_refile(self)
    end
    window:kill()
    self._windows[window.id] = nil
  end
end

---@private
---@param capture_window OrgCaptureWindow
---@return OrgProcessCaptureOpts | false
function Capture:_get_refile_vars(capture_window)
  local source_file = self.files:get(vim.api.nvim_buf_get_name(capture_window:get_bufnr()))
  local source_headline = nil
  if not capture_window.template.whole_file then
    source_headline = source_file:get_headlines()[1]
  end

  local opts = {
    source_file = source_file,
    source_headline = source_headline,
    destination_file = nil,
    destination_headline = nil,
    template = capture_window.template,
    capture_window = capture_window,
  }

  if self.on_pre_refile then
    self.on_pre_refile(self, opts)
  end

  local file = opts.template:get_target()
  if vim.fn.filereadable(file) == 0 then
    local choice = vim.fn.confirm(('Refile destination %s does not exist. Create now?'):format(file), '&Yes\n&No')
    if choice ~= 1 then
      utils.echo_error('Cannot proceed without a valid refile destination')
      return false
    end
    vim.fn.mkdir(vim.fn.fnamemodify(file, ':h'), 'p')
    vim.fn.writefile({}, file)
  end

  opts.destination_file = self.files:get(file)
  if opts.template.headline then
    local template_headline = opts.template.headline
    if type(template_headline) == 'function' then
      local ok, resolved_headline = pcall(template_headline)
      if not ok then
        utils.echo_error('Failed to resolve capture template headline')
        return false
      end
      template_headline = resolved_headline
    end
    if type(template_headline) ~= 'string' then
      utils.echo_error('Capture template headline function must return a string')
      return false
    end

    opts.destination_headline = opts.destination_file:find_headline_by_title(template_headline)
    if not opts.destination_headline then
      utils.echo_error(('Refile headline "%s" does not exist in "%s"'):format(template_headline, file))
      return false
    end
  end

  return opts
end

---@deprecated
---@private
function Capture:_setup_closing_note()
  return self:build_note_capture('Insert note for closed todo item')
end

---@private
---@param base_key string
---@param templates table<string, OrgCaptureTemplate>
function Capture:_get_subtemplates(base_key, templates)
  local subtemplates = {}
  for key, template in utils.sorted_pairs(templates) do
    if string.len(key) > 1 and string.sub(key, 1, 1) == base_key then
      subtemplates[string.sub(key, 2, string.len(key))] = template
    end
  end
  return subtemplates
end

---@private
---@param templates table<string, OrgCaptureTemplate>
function Capture:_create_menu_items(templates)
  local menu_items = {}
  for key, template in utils.sorted_pairs(templates) do
    if string.len(key) == 1 then
      local item = {
        key = key,
      }
      if type(template) == 'string' then
        item.label = template .. '...'
        item.action = function()
          self:_create_prompt(self:_get_subtemplates(key, templates))
        end
      elseif vim.tbl_count(template.subtemplates) > 0 then
        item.label = template.description .. '...'
        item.action = function()
          self:_create_prompt(template.subtemplates)
        end
      else
        item.label = template.description
        item.action = function()
          return self:open_template(template)
        end
      end
      table.insert(menu_items, item)
    end
  end
  return menu_items
end

---@private
---@return table<string, OrgFile>
function Capture:_get_autocompletion_files()
  local valid_destinations = {}
  local filenames = {}
  for _, file in ipairs(self.files:all()) do
    if not file:is_archive_file() then
      table.insert(valid_destinations, file)
      table.insert(filenames, file.filename)
    end
  end

  filenames = fs.trim_common_root(filenames)
  local result = {}

  for i, filename in ipairs(filenames) do
    result[filename .. '/'] = valid_destinations[i]
  end

  return result
end

---@private
---@param templates table<string, OrgCaptureTemplate>
function Capture:_create_prompt(templates)
  local menu = Menu:new({
    title = 'Select a capture template',
    items = self:_create_menu_items(templates),
    prompt = 'Template key',
  })
  menu:add_separator()
  menu:add_option({ label = 'Quit', key = 'q' })
  menu:add_separator({ icon = ' ', length = 1 })
  return menu:open()
end

---Open a PDF-note capture anchored to a PDF path / page / selection.
---Called by the `OrgPdfCapture` user command (driven by the Sioyek bridge)
---or programmatically via `require('orgmode').action('capture.open_pdf_note', opts)`.
---@param opts? { pdf_path?: string, page?: string|number, selection?: string }
---If no fields are provided, the bridge state file (org_pdf_notes.state_file) is read instead.
function Capture:open_pdf_note(opts)
  opts = opts or {}
  if opts.pdf_path == nil and opts.page == nil and opts.selection == nil then
    opts = self:_read_pdf_state() or opts
  end

  local pdf_path = opts.pdf_path or ''
  local page = opts.page ~= nil and tostring(opts.page) or ''
  local selection = opts.selection or ''
  local cfg = config.org_pdf_notes or {}

  -- Store only the basename in :PDF:; org_open_pdf resolves it against
  -- pdf_directories. This keeps the notes file portable across machines.
  local pdf_basename = pdf_path ~= '' and vim.fn.fnamemodify(pdf_path, ':t') or ''

  local target = pdf_notes.ensure_notes_layout(pdf_path, cfg, self.files:all())

  -- Open the notes file in the current window BEFORE the capture window opens,
  -- so once the capture is finalized (and the capture window closes) the notes
  -- file is visible underneath. The capture opens as a split on top; the refile
  -- then writes the new headline straight into this buffer.
  pcall(vim.cmd, 'edit ' .. vim.fn.fnameescape(target))

  -- One headline per note, titled by page so notes are distinguishable at a
  -- glance and follow_pdf_page can land on a recognizable headline. The page is
  -- 1-indexed (the bridge normalises sioyek's zero-indexed %{page_number} by
  -- +1), matching the sioyek UI and the --page flag the nvim->sioyek jump uses.
  local headline = page ~= '' and ('* p.' .. page) or '* %?'
  local content = {
    headline,
    ':PROPERTIES:',
    ':PDF:    ' .. pdf_basename,
    ':PAGE:   ' .. page,
    ':END:',
    '',
  }
  -- Selection is optional: PDFs that disallow copying send an empty selection,
  -- in which case we skip the quote block and the headline's page is the only
  -- reference.
  if selection ~= '' then
    table.insert(content, '#+begin_quote')
    for _, line in ipairs(vim.split(selection, '\n', { plain = true })) do
      table.insert(content, line)
    end
    table.insert(content, '#+end_quote')
    table.insert(content, '')
  end
  -- Cursor lands at the end for the user's own notes (only when we already used
  -- the page as the title; otherwise %? is in the headline).
  if page ~= '' then
    table.insert(content, '%?')
  end

  -- Insert the new headline in ascending page order — before the first existing
  -- note whose page is greater — with a blank line separating it from the
  -- previous note. See `_pdf_note_insertion_line` / `_insert_headline_at_line`.
  local template = Template:new({
    description = 'PDF note',
    template = content,
    target = target,
    target_line_fn = function(file)
      return self:_pdf_note_insertion_line(file, page)
    end,
  })
  return self:open_template(template)
end

---Jump the cursor to the PDF-note headline for `page` in the matching notes
---file. Driven by the Sioyek page-sync bridge (`:OrgPdfFollow`): bind Sioyek's
---page-navigation keys to chain `_pdf_sync` so each page turn follows in nvim.
---@param opts? { pdf_path?: string, page?: string|number }
function Capture:follow_pdf_page(opts)
  opts = opts or {}
  if opts.pdf_path == nil and opts.page == nil then
    opts = self:_read_pdf_state() or opts
  end
  local pdf_path = opts.pdf_path or ''
  local page = opts.page ~= nil and tostring(opts.page) or ''
  if page == '' then
    return utils.echo_error('OrgPdfFollow: no page given')
  end
  local cfg = config.org_pdf_notes or {}
  local notes = pdf_notes.find_notes_file(pdf_path, cfg, self.files:all())
  if vim.fn.filereadable(notes) == 0 then
    return utils.echo_error(('No notes file for %s'):format(pdf_path ~= '' and vim.fn.fnamemodify(pdf_path, ':t') or 'this PDF'))
  end

  -- Reuse a window already showing the notes file; otherwise open one (once).
  local bufnr = vim.fn.bufadd(notes)
  vim.fn.bufload(bufnr)
  local win = nil
  for _, w in ipairs(vim.api.nvim_list_wins()) do
    if vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_buf(w) == bufnr then
      win = w
      break
    end
  end
  if not win then
    if cfg.auto_open_notes == false then
      return utils.echo_info(('Notes for p.%s: %s'):format(page, vim.fn.fnamemodify(notes, ':t')))
    end
    vim.cmd('vsplit')
    win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(win, bufnr)
  end
  vim.api.nvim_set_current_win(win)

  local file = self.files:load_file_sync(notes)
  if not file then
    return utils.echo_error(('Could not parse notes file: %s'):format(notes))
  end
  local line = self:_headline_line_for_page(file, page)
  if line then
    vim.api.nvim_win_set_cursor(win, { line, 0 })
    -- Reveal the headline (zv) then centre it (zz) so the followed note stays
    -- in view on every page turn.
    vim.cmd('normal! zvzz')
    utils.echo_info(('%s · p.%s'):format(vim.fn.fnamemodify(notes, ':t'), page))
  else
    utils.echo_info(('No headline for page %s in %s'):format(page, vim.fn.fnamemodify(notes, ':t')))
  end
end

---Find the line of the headline describing `page`: exact :PAGE: match first,
---else the nearest preceding headline with a numeric :PAGE: <= page.
---@private
---@param file OrgFile
---@param page string
---@return number|nil
function Capture:_headline_line_for_page(file, page)
  local exact = file:find_headlines_with_property('PAGE', page)
  if exact[1] then
    return exact[1]:get_range().start_line
  end
  local target = tonumber(page)
  if not target then
    return nil
  end
  local best_line, best_page
  for _, h in ipairs(file:get_headlines()) do
    local hp = tonumber(h:get_property('PAGE') or '')
    if hp and hp <= target and (not best_page or hp > best_page) then
      best_page = hp
      best_line = h:get_range().start_line
    end
  end
  return best_line
end

---Where to insert a new PDF-note headline for `page` so the notes file stays in
---ascending page order: the start line of the first existing headline whose
---:PAGE: is strictly greater than `page` — the new note lands before it (and
---after any same-page notes). If none, or `page` isn't numeric, append at the
---end. The returned line is fed to `_insert_headline_at_line`.
---@private
---@param file OrgFile
---@param page string
---@return number  1-indexed insertion line
function Capture:_pdf_note_insertion_line(file, page)
  local target = tonumber(page)
  if target then
    for _, h in ipairs(file:get_headlines()) do
      local hp = tonumber(h:get_property('PAGE') or '')
      if hp and hp > target then
        return h:get_range().start_line
      end
    end
  end
  return vim.api.nvim_buf_line_count(file:bufnr()) + 1
end

---Make this nvim listen on the PDF-notes capture socket (the one
---`bin/org-pdf-bridge.sh` connects to), so the current instance can be attached
---after a normal `nvim` launch. Driven by `:OrgPdfListen`. `serverstart` throws
---when the socket is already taken (this nvim, another nvim, or a stale file);
---we swallow that — a peer holding the socket is exactly the desired state.
function Capture:ensure_listen_socket()
  local pipe = os.getenv('NVIM_PIPE') or ''
  local path = pipe ~= '' and pipe
    or (os.getenv('TMPDIR') or '/tmp') .. '/nvim-pdf-capture.sock'
  pcall(vim.fn.serverstart, path)
end

---Stop listening on the PDF-notes capture socket — the inverse of
---`ensure_listen_socket`. Driven by `:OrgPdfListenStop`. `serverstop` returns 0
---when this nvim never owned the socket (another nvim did, or it was launched
---with `--listen` and never called `:OrgPdfListen`); we pcall it so that, as on
---the start path, the no-op case is silent.
function Capture:stop_listen_socket()
  local pipe = os.getenv('NVIM_PIPE') or ''
  local path = pipe ~= '' and pipe
    or (os.getenv('TMPDIR') or '/tmp') .. '/nvim-pdf-capture.sock'
  pcall(vim.fn.serverstop, path)
end

---Read (and consume) the bridge state file written by the Sioyek helper script.
---@private
---@return { pdf_path: string, page: string, selection: string } | nil
function Capture:_read_pdf_state()
  local cfg = config.org_pdf_notes or {}
  local path = (cfg.state_file and cfg.state_file ~= '') and cfg.state_file
    or ((os.getenv('TMPDIR') or '/tmp') .. '/org-pdf-capture.json')
  path = vim.fn.expand(path)
  if vim.fn.filereadable(path) == 0 then
    return nil
  end
  local ok, data = pcall(vim.json.decode, table.concat(vim.fn.readfile(path), '\n'))
  vim.fn.delete(path)
  if not ok or type(data) ~= 'table' then
    return nil
  end
  return {
    pdf_path = data.pdf_path or '',
    page = data.page or '',
    selection = data.selection or '',
  }
end

return Capture
