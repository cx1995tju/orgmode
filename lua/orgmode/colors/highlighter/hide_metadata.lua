local config = require('orgmode.config')
local OrgMetadata = require('orgmode.org.metadata')

--- A line is considered a "metadata" fold start if it opens a drawer or holds a
--- planning info keyword. These are the folds we collapse to a blank row while
--- `vim.b.org_hide_metadata` is enabled.
local function is_metadata_foldstart(line)
  if line == nil then
    return false
  end
  -- Drawers: ":PROPERTIES:", ":LOGBOOK:", any ":SOME_NAME:" (uppercase).
  if line:match('^%s*:[%u_][%u_]+:') then
    return true
  end
  -- Planning lines: DEADLINE / SCHEDULED / CLOSED. Reuses the shared helper so
  -- the definition of "metadata" stays identical to the viewer / metadata helper.
  if OrgMetadata.is_planning_line(line) then
    return true
  end
  return false
end

--- Returns true when the hide feature is turned on for the given buffer.
local function is_enabled(bufnr)
  local b = vim.b[bufnr]
  return b ~= nil and b.org_hide_metadata == true
end

---@class OrgHideMetadata
---@field highlighter OrgHighlighter
---@field namespace number
---@field private cache table<number, table<number, boolean>>
---@field private cache_tick table<number, number>
local OrgHideMetadata = {}

---@param opts { highlighter: OrgHighlighter }
function OrgHideMetadata:new(opts)
  local data = {
    highlighter = opts.highlighter,
    namespace = vim.api.nvim_create_namespace('org_hide_metadata'),
    cache = setmetatable({}, { __mode = 'k' }),
    cache_tick = {},
  }
  setmetatable(data, self)
  self.__index = self
  return data
end

---@param bufnr number
---@return table<number, boolean> map of 1-indexed line numbers to hide
function OrgHideMetadata:_hidden_lines(bufnr)
  local tick = vim.api.nvim_buf_get_changedtick(bufnr)
  if self.cache[bufnr] and self.cache_tick[bufnr] == tick then
    return self.cache[bufnr]
  end
  -- Delegate to the shared detector so drawers + every planning line (including
  -- a second DEADLINE/SCHEDULED line, which the treesitter `plan` node misses)
  -- are hidden consistently with the viewer.
  local hidden = OrgMetadata.metadata_lines(bufnr)
  self.cache[bufnr] = hidden
  self.cache_tick[bufnr] = tick
  return hidden
end

--- Overlay-blank a single visible line (0-indexed) if it belongs to a metadata node.
--- Called from the decoration provider on every redrawn line, so it must be cheap.
---@param bufnr number
---@param line number 0-indexed line number
function OrgHideMetadata:on_line(bufnr, line)
  if not is_enabled(bufnr) then
    return
  end
  local hidden = self:_hidden_lines(bufnr)
  if not hidden[line + 1] then
    return
  end
  -- Folded lines are rendered by foldtext(); overlay extmarks do not apply to
  -- them, so leave the fold alone.
  if vim.fn.foldclosed(line + 1) ~= -1 then
    return
  end
  local text = vim.api.nvim_buf_get_lines(bufnr, line, line + 1, false)[1] or ''
  local width = vim.fn.strdisplaywidth(text)
  if width <= 0 then
    return
  end
  vim.api.nvim_buf_set_extmark(bufnr, self.namespace, line, 0, {
    virt_text = { { string.rep(' ', width), 'Conceal' } },
    virt_text_pos = 'overlay',
    priority = 200,
    ephemeral = self.highlighter._ephemeral,
  })
end

function OrgHideMetadata:on_detach(bufnr)
  self.cache[bufnr] = nil
  self.cache_tick[bufnr] = nil
end

local HIDE_FOLDTEXT = "v:lua.require('orgmode.colors.highlighter.hide_metadata').foldtext()"

--- Toggle metadata hiding for the given buffer (default: current).
--- Sets `vim.b.org_hide_metadata` and swaps the window-local `foldtext` so that
--- folded drawers also collapse to a blank row.
---@param bufnr? number
function OrgHideMetadata.toggle(bufnr)
  bufnr = bufnr or 0
  local enabled = not (vim.b[bufnr].org_hide_metadata or false)
  vim.b[bufnr].org_hide_metadata = enabled

  if enabled then
    vim.w.org_orgmode_foldtext_backup = vim.wo.foldtext
    vim.wo.foldtext = HIDE_FOLDTEXT
  else
    local backup = vim.w.org_orgmode_foldtext_backup
    if backup and backup ~= '' then
      vim.wo.foldtext = backup
    elseif config.ui.folds.colored then
      vim.wo.foldtext = ''
    else
      vim.wo.foldtext = "v:lua.require('orgmode.org.indent').foldtext()"
    end
    vim.w.org_orgmode_foldtext_backup = nil
  end

  -- Force the decoration provider + foldtext to re-evaluate.
  if vim.api.nvim_buf_is_valid(bufnr) then
    vim.api.nvim__redraw({ buf = bufnr, valid = false, flush = true })
  end
end

--- Foldtext used while the feature is on. Returns an empty string (a blank fold
--- row) for metadata folds so PROPERTIES / LOGBOOK drawers vanish; for any other
--- fold it delegates to the normal orgmode foldtext so headlines keep behaving.
--- NOTE: when colored folds are on, delegating via a function loses per-cell
--- treesitter color on the folded line (Neovim cannot apply syntax highlight to
--- text returned from a foldtext expression). The colored "..." ellipsis is still
--- drawn by the decoration provider. This only applies while the feature is on.
function OrgHideMetadata.foldtext()
  if is_enabled(0) then
    local foldstart_line = vim.fn.getline(vim.v.foldstart)
    if is_metadata_foldstart(foldstart_line) then
      return ''
    end
  end
  if config.ui.folds.colored then
    -- The decoration provider appends the colored ellipsis on top of this text.
    return vim.fn.getline(vim.v.foldstart)
  end
  return require('orgmode.org.indent').foldtext()
end

return OrgHideMetadata
