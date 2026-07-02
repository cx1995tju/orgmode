--- A transient read-only viewer that renders the current org document with all
--- metadata stripped out: PROPERTIES / LOGBOOK / custom drawers and the
--- DEADLINE / SCHEDULED / CLOSED planning lines simply are not copied into the
--- viewer buffer, so there are no blank rows and no in-place concealing — the
--- viewer is a real buffer whose lines just happen to exclude metadata.
---
--- Metadata is detected with treesitter (same nodes the fold/hide features use).
--- The viewer is rendered with the org treesitter highlighter for colors, but its
--- filetype is intentionally left unset so orgmode's FileType machinery (file
--- reload, capture mappings, fold startup) does not run on a throwaway buffer.

local METADATA_QUERY = [[
(property_drawer) @m
(drawer) @m
(plan) @m
]]

local Viewer = {}

---@param bufnr number
---@return table<number, boolean> set of 1-indexed original lines to omit
local function metadata_lines(bufnr)
  local skip = {}
  local ok, parser = pcall(vim.treesitter.get_parser, bufnr, 'org')
  if not ok or not parser then
    return skip
  end
  local trees = parser:parse()
  local tree = trees and trees[1]
  if not tree or tree:root():has_error() then
    return skip
  end
  local qok, query = pcall(vim.treesitter.query.parse, 'org', METADATA_QUERY)
  if not qok or not query then
    return skip
  end
  for _, node in query:iter_captures(tree:root(), bufnr, 0, -1) do
    local start_row, _, end_row, end_col = node:range()
    -- node:range() returns an exclusive end; convert to inclusive last row.
    local last_row = (end_col == 0) and (end_row - 1) or end_row
    for r = start_row, last_row do
      skip[r + 1] = true
    end
  end
  return skip
end

--- Open a floating, read-only viewer of {bufnr} (default: current buffer) with
--- every metadata line omitted. Replaces any viewer this module already opened.
---@param bufnr? number
function Viewer.open(bufnr)
  bufnr = bufnr or 0
  local utils = require('orgmode.utils')
  if not vim.api.nvim_buf_is_valid(bufnr) or vim.bo[bufnr].filetype ~= 'org' then
    utils.echo_error('Org viewer only works on org buffers')
    return
  end

  -- Reopen fresh each call so the viewer reflects the current buffer contents.
  if Viewer._win and vim.api.nvim_win_is_valid(Viewer._win) then
    vim.api.nvim_win_close(Viewer._win, true)
    Viewer._win = nil
  end

  local orig = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local skip = metadata_lines(bufnr)
  local view_lines, line_map = {}, {}
  for i, line in ipairs(orig) do
    if not skip[i] then
      view_lines[#view_lines + 1] = line
      line_map[#view_lines] = i
    end
  end

  local vbuf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(vbuf, 0, -1, false, view_lines)
  vim.bo[vbuf].buftype = 'nofile'
  vim.bo[vbuf].bufhidden = 'wipe'
  vim.bo[vbuf].swapfile = false
  vim.bo[vbuf].modifiable = false
  vim.bo[vbuf].readonly = true
  -- Org coloring via the treesitter highlighter directly; no filetype=org so we
  -- avoid triggering orgmode's FileType autocmds on the scratch buffer.
  pcall(vim.treesitter.start, vbuf, 'org')

  local width = math.min(math.floor(vim.o.columns * 0.85), 130)
  local height = math.floor(vim.o.lines * 0.85)
  local win = vim.api.nvim_open_win(vbuf, true, {
    relative = 'editor',
    row = math.floor((vim.o.lines - height) / 2),
    col = math.floor((vim.o.columns - width) / 2),
    width = width,
    height = height,
    border = 'rounded',
    title = ' Org viewer · metadata hidden (q close · Enter jump) ',
    title_pos = 'center',
  })
  Viewer._win = win
  vim.wo[win].number = true
  vim.wo[win].conceallevel = 2
  vim.wo[win].concealcursor = 'n'
  vim.wo[win].wrap = true
  vim.wo[win].cursorline = true
  vim.wo[win].foldenable = false

  local function close()
    if vim.api.nvim_win_is_valid(win) then
      vim.api.nvim_win_close(win, true)
    end
    if Viewer._win == win then
      Viewer._win = nil
    end
  end

  local opts = { buffer = vbuf, nowait = true, silent = true }
  vim.keymap.set('n', 'q', close, opts)
  vim.keymap.set('n', '<Esc>', close, opts)
  vim.keymap.set('n', '<CR>', function()
    local cursor = vim.api.nvim_win_get_cursor(win)
    local orig_line = line_map[cursor[1]] or 1
    close()
    if vim.api.nvim_buf_is_valid(bufnr) then
      vim.api.nvim_set_current_buf(bufnr)
      pcall(vim.api.nvim_win_set_cursor, 0, { orig_line, 0 })
      vim.cmd('normal! zv')
    end
  end, opts)

  -- Drop our handle if the window is closed by anything else (e.g. :q, :bd).
  vim.api.nvim_create_autocmd('BufWinLeave', {
    buffer = vbuf,
    once = true,
    callback = function()
      if Viewer._win == win then
        Viewer._win = nil
      end
    end,
  })
end

return Viewer
