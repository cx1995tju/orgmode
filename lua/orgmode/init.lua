_G.orgmode = _G.orgmode or {}
_G.Org = _G.Org or {}
---@type Org | nil
local instance = nil

local auto_instance_keys = {
  files = true,
  agenda = true,
  capture = true,
  clock = true,
  org_mappings = true,
  notifications = true,
  completion = true,
  links = true,
  diary = true,
}

---@class Org
---@field initialized boolean
---@field setup_called boolean
---@field files OrgFiles
---@field highlighter OrgHighlighter
---@field buffers OrgBuffers
---@field agenda OrgAgenda
---@field capture OrgCapture
---@field clock OrgClock
---@field completion OrgCompletion
---@field org_mappings OrgMappings
---@field notifications OrgNotifications
---@field links OrgLinks
---@field diary OrgDiary
local Org = {}
setmetatable(Org, {
  __index = function(tbl, key)
    if auto_instance_keys[key] then
      Org.instance()
    end
    return rawget(tbl, key)
  end,
})

function Org:new()
  require('orgmode.org.global')(self)
  self.initialized = false
  self.setup_called = false
  self:setup_autocmds()
  require('orgmode.config'):setup_ts_predicates()
  return self
end

function Org:init()
  if self.initialized then
    return
  end
  self.buffers = require('orgmode.state.buffers').init()
  require('orgmode.events').init()
  self.highlighter = require('orgmode.colors.highlighter'):new()
  require('orgmode.colors.highlights').define_highlights()
  self.files = require('orgmode.files')
    :new({
      paths = require('orgmode.config').org_agenda_files,
    })
  -- Create the index/tag-index objects (cheap) but DEFER the expensive build
  -- (decode the multi-MB cache JSON + fs_stat every agenda file) to the
  -- background. Every reader guards on `self.data`, so before the build
  -- finishes they return empty results -- no crashes. The build completes
  -- within a few hundred ms, well before any user action (agenda/capture/
  -- search) needs it. This keeps `init()` off the perceived open-file path
  -- (opening a document no longer waits for the index).
  self.files.index = require('orgmode.files.index'):new()
  self.files.tag_index = require('orgmode.files.tag_index'):new()
  vim.schedule(function()
    local _, index_changed = self.files.index:build_or_load(self.files:_files())
    self.files.tag_index:build_or_load(self.files.index, index_changed)
  end)

  -- Defer to the next event-loop tick. `Promise.map`'s executor pumps the
  -- first `concurrency` (50) load_file calls synchronously, which blocks
  -- ~200ms+ for large corpora. files:load is async-by-design (its promise is
  -- discarded here and never awaited in init), so kicking it off one tick
  -- later keeps that contract while removing the synchronous prefix.
  vim.schedule(function()
    self.files:load()
  end)
  self.links = require('orgmode.org.links'):new({ files = self.files })
  self.diary = require('orgmode.diary')
  self.agenda = require('orgmode.agenda'):new({
    files = self.files,
    highlighter = self.highlighter,
    links = self.links,
  })
  self.capture = require('orgmode.capture'):new({
    files = self.files,
  })
  self.completion = require('orgmode.org.autocompletion'):new({ files = self.files, links = self.links })
  self.org_mappings = require('orgmode.org.mappings'):new({
    capture = self.capture,
    agenda = self.agenda,
    files = self.files,
    links = self.links,
    completion = self.completion,
  })
  self.clock = require('orgmode.clock'):new({
    files = self.files,
  })
  self.statusline_debounced = require('orgmode.utils').debounce('statusline', function()
    return self.clock:get_statusline()
  end, 300)
  self.initialized = true
end

---@param file? string
function Org:reload(file)
  self:init()
  if self.files.index and file then
    file = vim.fn.resolve(vim.fn.fnamemodify(file, ':p'))
    self.files.index:rebuild_file(file)
    -- Update tag index for this file
    if self.files.tag_index then
      self.files.tag_index:update_file(file, self.files.index)
    end
  end
  return self.files:reload(file)
end

function Org:rebuild_index()
  self:init()
  if not self.files.index then
    return
  end
  local Index = require('orgmode.files.index')
  self.files.index = Index:new()
  self.files.index:build(self.files:_files())

  -- Rebuild tag index from the new headline index
  local TagIndex = require('orgmode.files.tag_index')
  self.files.tag_index = TagIndex:new()
  self.files.tag_index:build_or_load(self.files.index, true)

  local utils = require('orgmode.utils')
  local count = 0
  for _ in pairs(self.files.index.data.files) do
    count = count + 1
  end
  utils.echo_info(('Index rebuilt: %d files'):format(count))
end

function Org:setup_autocmds()
  local org_augroup = vim.api.nvim_create_augroup('orgmode_nvim', { clear = true })
  vim.api.nvim_create_autocmd('BufWinEnter', {
    pattern = { '*.org', '*.org_archive' },
    group = org_augroup,
    callback = function(event)
      if not vim.bo[event.buf].filetype or vim.bo[event.buf].filetype == '' then
        vim.bo[event.buf].filetype = 'org'
      end
    end,
  })
  vim.api.nvim_create_autocmd('BufWritePost', {
    pattern = { '*.org', '*.org_archive' },
    group = org_augroup,
    callback = function(event)
      self:reload(vim.fn.fnamemodify(event.file, ':p'))
    end,
  })
  vim.api.nvim_create_autocmd('FileType', {
    pattern = 'org',
    group = org_augroup,
    callback = function()
      -- Defer the per-file reload so it never blocks the FileType event /
      -- UIEnter. <afile> is expanded here because it is only valid inside
      -- this callback, not after the schedule.
      local file = vim.fn.expand('<afile>:p')
      vim.schedule(function()
        self:reload(file)
      end)
    end,
  })
  vim.api.nvim_create_autocmd('ColorScheme', {
    pattern = '*',
    group = org_augroup,
    callback = function()
      if self.initialized then
        require('orgmode.colors.highlights').define_highlights()
      end
    end,
  })

  vim.api.nvim_create_autocmd({ 'BufNew' }, {
    pattern = { '*.org', '*.org_archive' },
    group = org_augroup,
    callback = function(event)
      if self.buffers then
        self.buffers.add(event.buf)
      end
    end,
  })

  vim.api.nvim_create_autocmd('BufWipeout', {
    pattern = { '*.org', '*.org_archive' },
    group = org_augroup,
    callback = function(event)
      if self.buffers then
        self.buffers.remove(event.buf)
      end
    end,
  })
end

---@param opts? OrgConfigOpts
---@return Org
function Org.setup(opts)
  opts = opts or {}
  local config = require('orgmode.config'):extend(opts)
  config:install_grammar()
  instance = Org:new()
  instance.setup_called = true
  vim.defer_fn(function()
    if config.notifications.enabled and #vim.api.nvim_list_uis() > 0 then
      Org.files:load():next(vim.schedule_wrap(function()
        instance.notifications = require('orgmode.notifications')
          :new({
            files = Org.files,
          })
          :start_timer()
      end))
    end
    config:setup_mappings('global')
  end, 1)
  return instance
end

---@private
---@param cmd string
---@param opts string
function Org._set_dot_repeat(cmd, opts)
  local repeat_action = { string.format("'%s'", cmd) }
  if opts then
    table.insert(repeat_action, string.format("'%s'", opts))
  end
  vim.cmd(
    string.format(
      [[silent! call repeat#set("\<cmd>lua require('orgmode').action(%s)\<CR>")]],
      table.concat(repeat_action, ',')
    )
  )
end

---@param cmd string
---@param opts? any
function Org.action(cmd, opts)
  local parts = vim.split(cmd, '.', { plain = true })
  if #parts < 2 then
    return
  end
  local org = Org.instance()
  local item = nil
  for i = 1, #parts - 1 do
    local part = parts[i]
    if not item then
      item = org[part]
    else
      item = item[part]
    end
  end
  if item and item[parts[#parts]] then
    local method = item[parts[#parts]]
    local success, result = pcall(method, item, opts)
    if not success then
      if result.message then
        return require('orgmode.utils').echo_error(result.message)
      end
      if type(result) == 'string' then
        return require('orgmode.utils').echo_error(result)
      end
    end
    Org._set_dot_repeat(cmd, opts)
    return result
  end
end

function Org.cron(opts)
  local ok, result = pcall(function()
    local config = require('orgmode.config'):extend(opts or {})
    if not config.notifications.cron_enabled then
      return vim.cmd([[qa!]])
    end
    Org.files:load_sync(true, 20000)
    instance.notifications = require('orgmode.notifications')
      :new({
        files = Org.files,
      })
      :cron()
  end)

  if not ok then
    require('orgmode.utils').system_notification('Orgmode failed to run cron: ' .. tostring(result))
    return vim.cmd([[qa!]])
  end
end

function Org.instance()
  if not instance then
    instance = Org:new()
  end
  instance:init()
  return instance
end

function Org.destroy()
  if instance then
    instance = nil
    collectgarbage()
  end
end

function Org.is_setup_called()
  if not instance then
    return false
  end
  return instance.setup_called
end

function _G.orgmode.statusline()
  if not instance or not instance.initialized then
    return ''
  end
  return instance.statusline_debounced() or ''
end

return Org
