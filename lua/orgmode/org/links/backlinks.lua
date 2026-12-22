local api = vim.api
local utils = require('orgmode.utils')
local ns = api.nvim_create_namespace('orgmode_backlinks')
local panels = {}
local M = {}

local function target(file)
  local headline = file:get_closest_headline_or_nil()
  while headline do
    local id = vim.trim(headline:get_property('ID', false) or '')
    if id ~= '' then
      return id:lower(), headline:get_title()
    end
    headline = headline:get_parent_headline()
  end
  local id = vim.trim(file:get_property('ID') or '')
  return id ~= '' and id:lower() or nil, file:get_title()
end

local function document_targets(file)
  local targets, seen = {}, {}
  local function add(id, item, level)
    id = vim.trim(id or ''):lower()
    if id ~= '' and not seen[id] then
      seen[id] = true
      table.insert(targets, { id = id, title = item:get_title(), level = level })
    end
  end
  add(file:get_property('ID'), file)
  for _, headline in ipairs(file:get_headlines_including_archived()) do
    local id = headline:get_property('ID', false)
    if id then
      add(id, headline, headline:get_level())
    end
  end
  return { title = file:get_title(), targets = targets }
end

-- Keep source positions in bytes even when the displayed link has a short label.
local function scan(path, lines)
  local source = { links = {} }
  local block, category, title
  local preamble = true
  for row, line in ipairs(lines) do
    if preamble and not block and line:match('^%*+%s') then
      preamble = false
    end
    if block then
      if line:match('^%s*#%+') and line:lower():match('^%s*#%+end_' .. block .. '%s*$') then
        block = nil
      end
    elseif line:match('^%s*#%+') then
      local directive = line:lower()
      local kind = directive:match('^%s*#%+begin_([%w_]+)')
      if kind == 'src' or kind == 'example' or kind == 'comment' or kind == 'export' then
        block = kind
      end
      if preamble then
        local key = directive:match('^%s*#%+(%a+):')
        if key == 'category' then
          category = category or line:match(':%s*(%S.-)%s*$')
        elseif key == 'title' then
          title = title or line:match(':%s*(%S.-)%s*$')
        end
      end
    elseif line:find('[[', 1, true) and not line:match('^%s*#%s') then
      for col, body, after in line:gmatch('()%[%[[iI][dD]:([^%]].-)%]%]()') do
        local url = body:match('^[^%]]+')
        local id = vim.trim(url:match('^(.-)::') or url):lower()
        source.links[id] = source.links[id] or {}
        table.insert(source.links[id], {
          path = path, row = row, col = col, after = after, text = line,
          label = body:match('^.-%]%[(.+)'),
        })
      end
    end
  end
  if vim.fs.basename(path):lower() == 'index.org' then
    source.title = category or vim.fn.fnamemodify(path, ':h:t')
  else
    source.title = category or title or vim.fn.fnamemodify(path, ':t:r')
  end
  return source
end

local function plain(text)
  return (text:gsub('%[%[([^%]].-)%]%]', function(body)
    return body:match('^.-%]%[(.*)') or body
  end):gsub('%s+', ' '))
end

-- Show context around the actual occurrence, including on long paragraph lines.
local function preview(ref, title, indent)
  local before = plain(ref.text:sub(1, ref.col - 1)):gsub('^%s+', '')
  local after = plain(ref.text:sub(ref.after)):gsub('%s+$', '')
  local label = ref.label or title
  local length = vim.fn.strchars(before)
  if length > 40 then
    before = '…' .. vim.fn.strcharpart(before, length - 40)
  end
  if vim.fn.strchars(after) > 60 then
    after = vim.fn.strcharpart(after, 0, 60) .. '…'
  end
  local prefix = ('%s%d  %s'):format(indent, ref.row, before)
  return prefix .. label .. after, #prefix, #prefix + #label
end

-- Keep source order without walking every file once per target in a document.
local function references(panel)
  if not panel.by_id then
    local by_id = {}
    for _, path in ipairs(panel.paths) do
      local source = panel.sources[path]
      if source then
        for id, refs in pairs(source.links) do
          by_id[id] = by_id[id] or {}
          table.insert(by_id[id], { title = source.title, refs = refs })
        end
      end
    end
    panel.by_id = by_id
  end
  return panel.by_id
end

local function render(panel)
  local lines, highlights, rows = {}, {}, {}
  local function highlight(group, start, stop)
    table.insert(highlights, { row = #lines - 1, col = start, stop = stop, group = group })
  end
  local function add(text, group)
    table.insert(lines, text)
    if group then
      highlight(group, 0, #text)
    end
  end
  add('')
  highlight('Title', 0)
  local doc = panel.all and panel.document
  local targets = doc and doc.targets or (panel.node.id and { panel.node } or {})
  local indent = doc and '    ' or '  '
  add('  ' .. (doc or panel.node).title, 'Normal')
  local scope = doc and 'Node' or 'All'
  local pin = panel.pinned and 'Unpin' or 'Pin'
  add(('  Enter Open  a %s  p %s  r Refresh  q Close'):format(scope, pin), 'Comment')
  local count, first = 0, nil
  if not panel.loading then
    local by_id = references(panel)
    for _, node in ipairs(targets) do
      local groups = by_id[node.id]
      if doc and groups then
        add('')
        add('  ' .. (node.level and string.rep('*', node.level) .. ' ' .. node.title or 'File'), 'Title')
      end
      for _, group in ipairs(groups or {}) do
        if not doc then
          add('')
        end
        add(indent .. group.title, 'Directory')
        rows[#lines] = group.refs[1]
        for _, ref in ipairs(group.refs) do
          local text, start, stop = preview(ref, node.title, indent)
          add(text)
          highlight('LineNr', #indent, #indent + #tostring(ref.row))
          highlight('Special', start, stop)
          rows[#lines] = ref
          first = first or #lines
          count = count + 1
        end
      end
    end
  end
  lines[1] = ('  Backlinks (%d)%s%s'):format(count, doc and '  [Document]' or '', panel.pinned and '  [Pinned]' or '')
  if count == 0 then
    add('')
    local missing = doc and 'No IDs in document' or 'No ID on heading or file'
    add('  ' .. (#targets == 0 and missing or panel.loading and 'Loading…' or 'No backlinks'), 'Comment')
  end

  local buf = panel.buf
  local cursor = api.nvim_win_get_cursor(panel.win)[1]
  local selected = panel.rows[cursor]
  panel.rows = rows
  vim.bo[buf].modifiable = true
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  for _, mark in ipairs(highlights) do
    api.nvim_buf_set_extmark(buf, ns, mark.row, mark.col, {
      end_col = mark.stop or #lines[mark.row + 1],
      hl_group = mark.group,
    })
  end
  local keep = selected and rows[cursor] and rows[cursor].path == selected.path and rows[cursor].row == selected.row
  api.nvim_win_set_cursor(panel.win, { keep and cursor or first or 1, 0 })
end

local function active(panel)
  return panels[panel.tab] == panel and api.nvim_win_is_valid(panel.win) and api.nvim_win_get_buf(panel.win) == panel.buf
end

-- Pin both scopes together so switching modes after a jump keeps the same file.
local function sync_target(panel, pinning)
  if not active(panel) or panel.pinned or not api.nvim_win_is_valid(panel.editor) then
    return
  end
  local buf = api.nvim_win_get_buf(panel.editor)
  if vim.bo[buf].filetype ~= 'org' or api.nvim_buf_get_name(buf) == '' then
    return
  end
  local tick = api.nvim_buf_get_changedtick(buf)
  local changed = panel.document_buf ~= buf or panel.document_tick ~= tick
  if panel.all and not changed and not pinning then
    return
  end
  local id, title
  api.nvim_win_call(panel.editor, function()
    local file = panel.files:get_current_file()
    id, title = target(file)
    if changed and (panel.all or pinning) then
      panel.document = document_targets(file)
      panel.document_buf, panel.document_tick = buf, tick
    end
  end)
  if panel.all or id ~= panel.node.id or title ~= panel.node.title then
    panel.node = { id = id, title = title }
    return true
  end
end

local function read_source(path, buf, file)
  if buf and api.nvim_buf_is_loaded(buf) then
    return scan(path, api.nvim_buf_get_lines(buf, 0, -1, false))
  end
  if file and file.metadata.changedtick == 0 and not file:is_modified() then
    if file.content:find('[[', 1, true) then
      return scan(path, file.lines)
    end
    return
  end
  local ok, lines = pcall(vim.fn.readfile, path)
  if ok then
    return scan(path, lines)
  end
end

-- Scan only while the sidebar is open. Yield between batches so a large wiki
-- does not block navigation. A refresh supersedes any unfinished scan.
local function refresh(panel, force)
  local index = panel.files.index
  local cached = not force and index and index.data
  local paths = cached and vim.tbl_keys(cached.files) or panel.files:_files()
  table.sort(paths)
  if not cached then
    paths = vim.fn.uniq(paths)
  end
  panel.paths, panel.sources, panel.loading = paths, {}, true
  panel.by_id = nil
  render(panel)
  local buffers = {}
  for _, buf in ipairs(api.nvim_list_bufs()) do
    if api.nvim_buf_is_loaded(buf) and vim.bo[buf].filetype == 'org' then
      buffers[vim.fn.resolve(api.nvim_buf_get_name(buf))] = buf
    end
  end
  local i = 1
  local function batch()
    if not active(panel) or paths ~= panel.paths then
      return
    end
    local start = vim.uv.hrtime()
    while i <= #paths do
      local path = paths[i]
      -- TextChanged may already have supplied a newer snapshot.
      if not panel.sources[path] then
        local file = not force and panel.files.files[path]
        panel.sources[path] = read_source(path, buffers[path], file)
      end
      i = i + 1
      if vim.uv.hrtime() - start > 5000000 then
        return vim.schedule(batch)
      end
    end
    panel.loading = false
    render(panel)
  end
  vim.schedule(batch)
end

local function jump(panel)
  local ref = panel.rows[api.nvim_win_get_cursor(panel.win)[1]]
  if not ref then
    return
  end
  if vim.fn.filereadable(ref.path) == 0 and vim.fn.bufloaded(ref.path) == 0 then
    return utils.echo_warning('Source not found. Press r to refresh backlinks.')
  end
  if not api.nvim_win_is_valid(panel.editor) then
    vim.cmd('leftabove vnew')
    panel.editor = api.nvim_get_current_win()
  end
  api.nvim_set_current_win(panel.editor)
  utils.goto_file_line(ref.path, ref.row)
  vim.fn.cursor(ref.row, ref.col)
  vim.cmd('normal! zvzz')
end

function M.toggle(files)
  local tab = api.nvim_get_current_tabpage()
  if panels[tab] and active(panels[tab]) then
    return api.nvim_win_close(panels[tab].win, true)
  end
  local buf = api.nvim_create_buf(false, true)
  local editor = api.nvim_get_current_win()
  local win = api.nvim_open_win(buf, false, { split = 'right', win = editor })
  local panel = {
    tab = tab, buf = buf, win = win, editor = editor, files = files,
    rows = {}, paths = {}, sources = {}, node = { title = '' },
  }
  panels[tab] = panel
  vim.bo[buf].bufhidden = 'wipe'
  vim.bo[buf].undolevels = -1
  vim.bo[buf].filetype = 'orgbacklinks'
  api.nvim_win_set_width(win, math.min(48, math.floor(vim.o.columns * 0.4)))
  local wo = vim.wo[win]
  wo.number, wo.relativenumber, wo.signcolumn, wo.foldcolumn = false, false, 'no', '0'
  wo.wrap, wo.linebreak, wo.breakindent, wo.cursorline, wo.winfixwidth = true, true, true, true, true

  local group = api.nvim_create_augroup('orgmode_backlinks_' .. buf, {})
  api.nvim_create_autocmd('BufWipeout', {
    group = group,
    buffer = buf,
    callback = function()
      if panels[tab] == panel then
        panels[tab] = nil
      end
      api.nvim_del_augroup_by_id(group)
    end,
  })
  local update = utils.debounce('orgmode_backlinks_' .. tab, function()
    if sync_target(panel) then
      render(panel)
    end
  end, 80)
  api.nvim_create_autocmd({ 'CursorMoved', 'BufEnter', 'WinEnter' }, {
    group = group,
    callback = function(event)
      if tab == api.nvim_get_current_tabpage() and vim.bo[event.buf].filetype == 'org' then
        panel.editor = api.nvim_get_current_win()
        update()
      end
    end,
  })
  api.nvim_create_autocmd({ 'TextChanged', 'InsertLeave', 'BufWritePost' }, {
    group = group,
    pattern = { '*.org', '*.org_archive' },
    callback = function(event)
      local path = vim.fn.resolve(api.nvim_buf_get_name(event.buf))
      if active(panel) and vim.tbl_contains(panel.paths, path) then
        panel.sources[path] = scan(path, api.nvim_buf_get_lines(event.buf, 0, -1, false))
        panel.by_id = nil
        render(panel)
      end
      update()
    end,
  })

  local function map(key, desc, callback)
    vim.keymap.set('n', key, callback, { buffer = buf, desc = desc, silent = true })
  end
  map('<CR>', 'Open reference', function() jump(panel) end)
  map('a', 'Toggle document backlinks', function()
    panel.all = not panel.all
    sync_target(panel)
    render(panel)
  end)
  map('p', 'Pin or follow', function()
    if panel.pinned then
      panel.pinned = false
      sync_target(panel)
    else
      sync_target(panel, true)
      panel.pinned = panel.all or panel.node.id ~= nil
    end
    render(panel)
  end)
  map('r', 'Refresh backlinks', function() refresh(panel, true) end)
  map('q', 'Close backlinks', function()
    if vim.fn.winnr('$') == 1 then
      vim.cmd.enew()
    else
      api.nvim_win_close(win, true)
    end
  end)
  sync_target(panel)
  refresh(panel)
end

return M
