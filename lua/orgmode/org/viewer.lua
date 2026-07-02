--- A transient viewer that mirrors what the source window currently shows
--- (i.e. the state restored by `:loadview`), with every metadata line removed.
---
--- "Mirrors what the window shows" means: for each line that is visible in the
--- source window we copy it verbatim; for each closed fold we copy ONLY its first
--- line (the fold header) — the folded-away content is not copied, exactly like
--- the collapsed view you see after `:loadview`. Metadata (drawers + planning
--- lines) is then filtered out of those copied lines, so a folded `:PROPERTIES:`
--- header disappears too.
---
--- The viewer buffer is a real scratch buffer with `filetype = org`, so all
--- orgmode features (folding, navigation, timestamps, …) work inside it. Folds
--- start fully open so the loadview-filtered content is shown flat; fold with
--- zc / zM as usual. q/Esc close, Enter jumps to the matching source line.

local config = require('orgmode.config')
local OrgMetadata = require('orgmode.org.metadata')

local Viewer = {}

--- Collect the source line numbers that are currently displayed in {win}: every
--- unfolded line, plus the first line of each closed fold (the fold header).
---@param bufnr number
---@param win number
---@return number[] src line numbers in display order
local function displayed_lines(bufnr, win)
  local total = vim.api.nvim_buf_line_count(bufnr)
  local result = {}
  vim.api.nvim_win_call(win, function()
    local lnum = 1
    while lnum <= total do
      local fc = vim.fn.foldclosed(lnum)
      if fc == -1 then
        result[#result + 1] = lnum
        lnum = lnum + 1
      else
        -- Inside a closed fold: only its first line is shown. Skip the rest.
        result[#result + 1] = fc
        local fe = vim.fn.foldclosedend(fc)
        lnum = (fe and fe > 0) and (fe + 1) or (lnum + 1)
      end
    end
  end)
  return result
end

--- Open a floating viewer of {bufnr}. With no arg, the current buffer is used.
--- The viewer mirrors the loadview-displayed content of the source window with
--- metadata omitted. Re-triggering from inside a viewer reopens its source.
---@param bufnr? number
function Viewer.open(bufnr)
  local utils = require('orgmode.utils')
  local cur_buf = vim.api.nvim_get_current_buf()

  -- Resolve a concrete source buffer. Two pitfalls to avoid:
  --   * `bufnr or 0` then `getbufline(0, …)` returns empty (0 is not "current"
  --     for getbufline), so always pin the real buffer number.
  --   * the viewer buffer itself is `filetype = org` and carries the mapping,
  --     so pressing the key while inside a viewer would re-filter the viewer.
  --     Redirect to the tracked source buffer in that case.
  bufnr = (bufnr == nil or bufnr == 0) and cur_buf or bufnr
  if vim.b[bufnr] and vim.b[bufnr].org_is_viewer then
    bufnr = Viewer._source_buf or cur_buf
  end
  if not vim.api.nvim_buf_is_valid(bufnr) or vim.bo[bufnr].filetype ~= 'org' then
    utils.echo_error('Org viewer only works on org buffers')
    return
  end

  -- Source window: a non-viewer window that displays bufnr (its fold state is
  -- what we mirror). Falls back to the current window.
  local src_win
  for _, w in ipairs(vim.api.nvim_list_wins()) do
    if vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_buf(w) == bufnr and not (vim.w[w] and vim.w[w].org_is_viewer) then
      src_win = w
      break
    end
  end
  src_win = src_win or vim.api.nvim_get_current_win()

  -- Reopen fresh each call so the viewer reflects the current fold state.
  if Viewer._win and vim.api.nvim_win_is_valid(Viewer._win) then
    vim.api.nvim_win_close(Viewer._win, true)
    Viewer._win = nil
  end

  local skip = OrgMetadata.metadata_lines(bufnr)
  local shown = displayed_lines(bufnr, src_win)
  -- Snapshot source text once (concrete bufnr is required; getbufline(0) is empty).
  local src_text = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)

  local view_lines, line_map = {}, {}
  for _, src_lnum in ipairs(shown) do
    if not skip[src_lnum] then
      view_lines[#view_lines + 1] = src_text[src_lnum] or ''
      line_map[#view_lines] = src_lnum
    end
  end

  local vbuf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(vbuf, 0, -1, false, view_lines)
  vim.bo[vbuf].buftype = 'nofile'
  vim.bo[vbuf].bufhidden = 'wipe'
  vim.bo[vbuf].swapfile = false
  vim.b[vbuf].org_is_viewer = true
  Viewer._source_buf = bufnr

  -- Position the viewer to exactly cover the source window.
  local pos = vim.api.nvim_win_get_position(src_win)
  local src_row, src_col = pos[1], pos[2]
  local src_width = vim.api.nvim_win_get_width(src_win)
  local src_height = vim.api.nvim_win_get_height(src_win)
  local win = vim.api.nvim_open_win(vbuf, true, {
    relative = 'editor',
    row = src_row,
    col = src_col,
    width = src_width,
    height = src_height,
    border = 'rounded',
    title = ' Org viewer (q close · Enter jump) ',
    title_pos = 'center',
  })
  Viewer._win = win
  vim.w[win].org_is_viewer = true

  -- filetype=org so the user gets full orgmode (highlights, folds, mappings,
  -- timestamps, …) inside the viewer. The orgmode FileType reload autocmd is a
  -- harmless no-op on this throwaway nofile buffer.
  vim.bo[vbuf].filetype = 'org'

  -- Explicitly arm treesitter folding on the viewer window. The ftplugin sets
  -- these via vim.opt_local, but that does not reliably land on the floating
  -- window, so set them directly here.
  vim.wo[win].foldmethod = 'expr'
  vim.wo[win].foldexpr = 'v:lua.vim.treesitter.foldexpr()'
  -- Start the viewer flat (foldlevel 99) so the loadview-filtered content is
  -- visible as-is, but keep folding enabled for the user (zc / zM / …).
  vim.wo[win].foldenable = true
  vim.wo[win].foldlevel = 99
  if config.ui.folds.colored then
    vim.wo[win].foldtext = ''
  else
    vim.wo[win].foldtext = "v:lua.require('orgmode.org.indent').foldtext()"
  end
  vim.wo[win].number = true
  vim.wo[win].conceallevel = 2
  vim.wo[win].concealcursor = 'n'
  vim.wo[win].wrap = true
  vim.wo[win].cursorline = true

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
    if vim.api.nvim_buf_is_valid(bufnr) and vim.api.nvim_win_is_valid(src_win) then
      vim.api.nvim_set_current_win(src_win)
      pcall(vim.api.nvim_win_set_cursor, src_win, { orig_line, 0 })
      vim.cmd('normal! zv')
    end
  end, opts)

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
