local current_file_path = string.sub(debug.getinfo(1, 'S').source, 2)
local docs_dir = vim.fn.fnamemodify(current_file_path, ':p:h:h:h:h') .. '/docs'

---@param orgmode Org
---@param config OrgConfig
local function generate_agenda_object(orgmode, config)
  local Agenda = setmetatable({}, {
    __call = function()
      return orgmode.agenda:prompt()
    end,
  })

  local agenda_keys = vim.tbl_map(function(command)
    return command.key
  end, require('orgmode.agenda.commands'))
  if config.org_agenda_custom_commands then
    for key, _ in pairs(config.org_agenda_custom_commands) do
      table.insert(agenda_keys, key)
    end
  end

  table.sort(agenda_keys)

  for _, key in ipairs(agenda_keys) do
    Agenda[key] = function()
      return orgmode.agenda:open_by_key(key)
    end
  end

  return Agenda
end

---@param orgmode Org
---@param config OrgConfig
local function generate_capture_object(orgmode, config)
  local Capture = setmetatable({}, {
    __call = function()
      return orgmode.capture:prompt()
    end,
  })

  for key, _ in pairs(config.org_capture_templates or {}) do
    Capture[key] = function()
      return orgmode.capture:open_template_by_shortcut(key)
    end
  end

  return Capture
end

---@param orgmode Org
local build = function(orgmode)
  local config = require('orgmode.config')

  local OrgGlobal = {
    help = function()
      vim.cmd(('tabnew %s'):format(('%s/%s'):format(docs_dir, 'index.org')))
      vim.cmd(('tcd %s'):format(docs_dir))
    end,

    helpgrep = function()
      orgmode.agenda:open_view('search', {
        agenda_files = ('%s/**/*'):format(docs_dir),
      })
    end,

    install_treesitter_grammar = function()
      local installed = require('orgmode.config'):install_grammar()
      if not installed then
        local choice =
          vim.fn.confirm('Treesitter grammar is already installed. Do you want to re-install it?', '&Yes\n&No', 2)
        if choice == 1 then
          return require('orgmode.config'):reinstall_grammar()
        end
      end
    end,

    agenda = generate_agenda_object(orgmode, config),
    capture = generate_capture_object(orgmode, config),

    store_link = function()
      ---@type OrgHeadline | nil
      local headline = nil
      if vim.bo.filetype == 'orgagenda' then
        headline = orgmode.agenda:get_headline_at_cursor()
      elseif vim.bo.filetype == 'org' then
        headline = orgmode.files:get_current_file():get_closest_headline_or_nil()
      end
      if not headline then
        require('orgmode.utils').echo_error('No headline found')
        return
      end
      headline.file
        :update(function()
          orgmode.links:store_link_to_headline(headline)
        end)
        :wait()
      return require('orgmode.utils').echo_info('Stored: ' .. headline:get_title())
    end,
    indent_mode = function()
      require('orgmode.ui.virtual_indent').toggle_buffer_indent_mode()
    end,

    hide_metadata = function()
      require('orgmode.colors.highlighter.hide_metadata').toggle()
    end,

    fold_drawers = function()
      local count = require('orgmode.org.folds').fold_drawers()
      require('orgmode.utils').echo_info(('Folded %d drawer(s)'):format(count))
    end,

    viewer = function()
      require('orgmode.org.viewer').open()
    end,

    rebuild_index = function()
      orgmode:rebuild_index()
    end,
  }

  _G.Org = OrgGlobal
end

---@param opts string[]
---@return table
local function resolve_item(opts)
  ---@type table
  local obj = _G.Org
  for _, opt in ipairs(opts) do
    if type(obj) ~= 'table' then
      return obj
    end
    if obj[opt] then
      obj = obj[opt]
    end
  end

  return obj
end

vim.api.nvim_create_user_command('Org', function(opts)
  local item = resolve_item(opts.fargs)
  if item and (type(item) == 'function' or (getmetatable(item) and getmetatable(item).__call)) then
    return item()
  end
  require('orgmode.utils').echo_error(('Invalid command "Org %s"'):format(opts.args))
end, {
  nargs = '+',
  complete = function(arg_lead, cmd_line)
    local opts = vim.split(cmd_line:sub(5), '%s+')
    local item = resolve_item(opts)
    if type(item) ~= 'table' then
      return {}
    end
    local list = vim.tbl_keys(item)

    if arg_lead == '' then
      return list
    end
    return vim.fn.matchfuzzy(list, arg_lead)
  end,
})

-- Open a PDF-note capture. Driven by the Sioyek bridge:
--   :OrgPdfCapture <pdf_path> [page] [selection...]
-- With no arguments it reads context from the bridge state file
-- (org_pdf_notes.state_file), which is how the external script invokes it.
vim.api.nvim_create_user_command('OrgPdfCapture', function(opts)
  local args = opts.fargs
  local o = {}
  if #args >= 1 then
    o.pdf_path = args[1]
  end
  if #args >= 2 then
    o.page = args[2]
  end
  if #args >= 3 then
    o.selection = table.concat(vim.list_slice(args, 3), ' ')
  end
  require('orgmode').action('capture.open_pdf_note', o)
end, {
  nargs = '*',
  desc = 'Open a PDF-note capture (args: pdf_path [page] [selection...]); no args reads the Sioyek bridge state file',
})

-- Jump the cursor to the PDF-note headline for the current page. Driven by the
-- Sioyek page-sync bridge so each page turn follows in nvim.
--   :OrgPdfFollow <pdf_path> <page>
-- No args reads the bridge state file (how the external script invokes it).
vim.api.nvim_create_user_command('OrgPdfFollow', function(opts)
  local args = opts.fargs
  local o = {}
  if #args >= 1 then
    o.pdf_path = args[1]
  end
  if #args >= 2 then
    o.page = args[2]
  end
  require('orgmode').action('capture.follow_pdf_page', o)
end, {
  nargs = '*',
  desc = 'Jump to the PDF-note headline for a page (args: pdf_path page); no args reads the bridge state file',
})

-- Open the PDF (and page) named in the current headline's :PDF:/:PAGE:
-- properties in the configured viewer (sioyek by default). Same handler as the
-- `org_open_pdf` mapping, exposed as a command so it is reachable from the
-- command line / remote-invokable.
vim.api.nvim_create_user_command('OrgOpenPdf', function()
  require('orgmode').action('org_mappings.open_pdf')
end, {
  range = true,
  desc = 'Open the PDF/page in the :PDF:/:PAGE: properties of the current headline',
})

-- Make the current nvim listen on the PDF-notes capture socket — the one
-- `bin/org-pdf-bridge.sh` connects to — if it isn't already. Lets the user
-- attach the current instance after a normal `nvim` launch instead of starting
-- with `nvim --listen <socket>`. No-op if this (or another) nvim already owns
-- the socket.
vim.api.nvim_create_user_command('OrgPdfListen', function()
  require('orgmode').action('capture.ensure_listen_socket')
end, {
  desc = 'Listen for the PDF-notes bridge on the capture socket (no-op if already held)',
})

-- Reverse of `:OrgPdfListen`: stop listening on the PDF-notes capture socket.
-- Handy when you want another nvim instance to take over the bridge without
-- restarting this one. No-op if this nvim never owned the socket.
vim.api.nvim_create_user_command('OrgPdfListenStop', function()
  require('orgmode').action('capture.stop_listen_socket')
end, {
  desc = 'Stop listening for the PDF-notes bridge on the capture socket (no-op if not held)',
})

return build
