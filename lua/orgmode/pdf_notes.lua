local utils = require('orgmode.utils')

---Shared resolution + viewer logic for the PDF-notes integration
---(`org_pdf_notes`). Both `capture` (locating the per-PDF notes org file) and
---the `org_open_pdf` mapping (locating the PDF and launching the viewer) go
---through here, so file-pairing and viewer behaviour stay in one place.
---
---File pairing is by *basename*: a PDF `papers/foo.pdf` is paired with the
---first `foo.org` (or `foo/index.org`) found under `notes_directory`. The
---reverse direction resolves a bare filename in a headline's `:PDF:` property
---against `pdf_directories`.
local PdfNotes = {}

---A viewer adapter turns an open-PDF request into a list of argv lists (one or
---more commands run in sequence, e.g. open then search). Each adapter controls
---how many commands it needs.
---@alias PdfViewerAdapter { build: fun(ctx: PdfViewerCtx): string[][] }
---@class PdfViewerCtx
---@field executable string  resolved viewer executable (cfg.viewer)
---@field cfg OrgPdfNotesConfig
---@field pdf_path string     absolute path to the PDF
---@field page string         page number as a string ('' = no page)
---@field search_text string  optional text to highlight on the page ('' = none)

---@type table<string, PdfViewerAdapter>
local viewers = {}

-- Generic flag-driven adapter: one command — page flag + optional reuse flag
-- + pdf path. Fallback for any viewer whose name doesn't match a registered
-- adapter. Ignores `search_text` (the search-via-IPC feature is sioyek-specific).
viewers.generic = {
  build = function(ctx)
    local cmd = { ctx.executable }
    if ctx.page ~= '' and ctx.cfg.viewer_page_flag and ctx.cfg.viewer_page_flag ~= '' then
      table.insert(cmd, ctx.cfg.viewer_page_flag)
      table.insert(cmd, ctx.page)
    end
    if ctx.cfg.viewer_reuse_flag and ctx.cfg.viewer_reuse_flag ~= '' then
      table.insert(cmd, ctx.cfg.viewer_reuse_flag)
    end
    table.insert(cmd, ctx.pdf_path)
    return { cmd }
  end,
}

-- Sioyek adapter: opens/focuses the PDF at the page, then — when there's a
-- quote snippet — runs sioyek's `search` command over IPC so the snippet is
-- highlighted (and navigated to). We use `--execute-command search` rather than
-- `--focus-text`: --execute-command is the documented IPC path and reliably
-- reaches the running instance, whereas --focus-text was being dropped by the
-- single-instance handoff.
viewers.sioyek = {
  build = function(ctx)
    local open_cmd = { ctx.executable }
    if ctx.page ~= '' and ctx.cfg.viewer_page_flag and ctx.cfg.viewer_page_flag ~= '' then
      table.insert(open_cmd, ctx.cfg.viewer_page_flag)
      table.insert(open_cmd, ctx.page)
    end
    if ctx.cfg.viewer_reuse_flag and ctx.cfg.viewer_reuse_flag ~= '' then
      table.insert(open_cmd, ctx.cfg.viewer_reuse_flag)
    end
    table.insert(open_cmd, ctx.pdf_path)
    local cmds = { open_cmd }
    if ctx.search_text and ctx.search_text ~= '' then
      table.insert(cmds, {
        ctx.executable,
        '--execute-command', 'search',
        '--execute-command-data', ctx.search_text,
      })
    end
    return cmds
  end,
}

---Register a custom viewer adapter (e.g. for zathura, Skim, ...).
---Call from your config: `require('orgmode.pdf_notes').register_viewer('zathura', { build = ... })`.
---@param name string  key matched against the viewer executable's basename (or `viewer_engine`)
---@param adapter PdfViewerAdapter
function PdfNotes.register_viewer(name, adapter)
  viewers[name] = adapter
end

---Pick the executable path and adapter for the configured viewer.
---Engine resolution: explicit `cfg.viewer_engine` wins, otherwise the
---executable's basename (so `/Applications/sioyek.app/.../sioyek` -> "sioyek"),
---otherwise the generic flag-driven fallback.
---@param cfg OrgPdfNotesConfig
---@return string executable, PdfViewerAdapter adapter, string engine_name
local function resolve_engine(cfg)
  local executable = (cfg.viewer and cfg.viewer ~= '') and cfg.viewer or 'sioyek'
  local engine_name = (cfg.viewer_engine and cfg.viewer_engine ~= '') and cfg.viewer_engine
    or vim.fn.fnamemodify(executable, ':t')
  local adapter = viewers[engine_name] or viewers.generic
  return executable, adapter, viewers[engine_name] and engine_name or 'generic'
end

---@private
---@param f OrgFile|string
---@return string
local function filename_of(f)
  return type(f) == 'table' and f.filename or f
end

---UUID v4 (RFC 4122): version/variant bits fixed, the rest random. Not
---cryptographically hardened — plenty for file IDs. Seeded once from os.time +
---hrtime so back-to-back calls (note + index) and successive runs all differ.
local _uuid_seeded = false
local function uuid_v4()
  if not _uuid_seeded then
    _uuid_seeded = true
    math.randomseed(((os.time() * 1000) + (vim.loop.hrtime() % 1000)) % 0x7fffffff)
  end
  return (string.gsub('xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx', '[xy]', function(c)
    local v = (c == 'x') and math.random(0, 15) or math.random(8, 11)
    return string.format('%X', v)
  end))
end

---Header lines for a per-PDF notes file. Title/category carry the `-note` suffix
---so the file is distinguishable from its PDF and from the sibling index.org.
---@param stem string  PDF filename stem
---@param id string     file :ID: value
---@param author string
---@param date string   YYYY-MM-DD
---@return string[]
local function note_file_lines(stem, id, author, date)
  return {
    ':PROPERTIES:',
    ':ID: ' .. id,
    ':END:',
    '#+AUTHOR: ' .. author,
    '#+DATE: ' .. date,
    '#+TITLE: ' .. stem .. '-note',
    '#+CATEGORY: ' .. stem .. '-note',
    '#+FILETAGS: ',
    '#+NOINHERIT:',
    '',
  }
end

---Header lines for a per-PDF index.org, plus a `* Note` headline whose =[[id:]]=
---link targets the sibling notes file (resolved by orgmode through its :ID:).
---@param stem string   PDF filename stem
---@param id string     index file :ID: value
---@param note_id string notes file :ID: value (link target)
---@param author string
---@param date string    YYYY-MM-DD
---@return string[]
local function index_file_lines(stem, id, note_id, author, date)
  return {
    ':PROPERTIES:',
    ':ID: ' .. id,
    ':END:',
    '#+AUTHOR: ' .. author,
    '#+DATE: ' .. date,
    '#+TITLE: ' .. stem,
    '#+CATEGORY: ' .. stem,
    '#+FILETAGS: ',
    '#+NOINHERIT:',
    '',
    '* Note',
    '[[id:' .. note_id .. '][' .. stem .. '-note]]',
    '',
  }
end

---Resolve the notes org file for a PDF by basename.
---Search order:
---   1. `<stem>-note.org`  — recursive, under `notes_directory` (current layout)
---   2. `<stem>.org`        — recursive, under `notes_directory` (legacy)
---   3. a loaded agenda file matching either name
---   4. derived default `notes_directory/<stem>/<stem>-note.org` (created lazily)
---@param pdf_path string  full path or bare filename; only the stem is used
---@param cfg OrgPdfNotesConfig
---@param agenda_files? OrgFile[]|string[]  loaded agenda files (optional fallback)
---@return string notes_path
function PdfNotes.find_notes_file(pdf_path, cfg, agenda_files)
  local stem = (pdf_path and pdf_path ~= '') and vim.fn.fnamemodify(pdf_path, ':t:r') or 'pdf-notes'
  local note_name = stem .. '-note.org'
  local legacy_name = stem .. '.org'

  local dir = cfg.notes_directory and vim.fn.expand(cfg.notes_directory) or ''
  if dir ~= '' then
    -- 1. <stem>-note.org (current layout: notes_directory/<stem>/<stem>-note.org)
    local found = vim.fs.find(function(name)
      return name == note_name
    end, { path = dir, type = 'file', limit = 1 })
    if found[1] then
      return vim.fn.resolve(found[1])
    end
    -- 2. legacy <stem>.org
    local found_legacy = vim.fs.find(function(name)
      return name == legacy_name
    end, { path = dir, type = 'file', limit = 1 })
    if found_legacy[1] then
      return vim.fn.resolve(found_legacy[1])
    end
  end

  -- 3. agenda files
  for _, f in ipairs(agenda_files or {}) do
    local fn = filename_of(f)
    local t = vim.fn.fnamemodify(fn, ':t')
    if t == note_name or t == legacy_name then
      return fn
    end
  end

  -- 4. derived default path (ensure_notes_layout creates it on demand)
  return PdfNotes.notes_paths(pdf_path, cfg).note
end

---Compute the canonical per-PDF layout paths (no IO). With `notes_directory`
---set the layout is `notes_directory/<stem>/` holding `<stem>-note.org` plus a
---sibling `index.org`; without it, a single `<stem>-note.org` (no folder/index).
---@param pdf_path string
---@param cfg OrgPdfNotesConfig
---@return { stem: string, dir: string, note: string, index: string|nil }
function PdfNotes.notes_paths(pdf_path, cfg)
  local stem = (pdf_path and pdf_path ~= '') and vim.fn.fnamemodify(pdf_path, ':t:r') or 'pdf-notes'
  local note_name = stem .. '-note.org'
  local dir = cfg.notes_directory and vim.fn.expand(cfg.notes_directory) or ''
  if dir == '' then
    return {
      stem = stem,
      dir = '',
      note = vim.fn.resolve(vim.fn.fnamemodify(note_name, ':p')),
      index = nil,
    }
  end
  local sub = vim.fn.resolve(vim.fn.fnamemodify(dir .. '/' .. stem, ':p'))
  return {
    stem = stem,
    dir = sub,
    note = vim.fn.resolve(vim.fn.fnamemodify(sub .. '/' .. note_name, ':p')),
    index = vim.fn.resolve(vim.fn.fnamemodify(sub .. '/index.org', ':p')),
  }
end

---Make sure the per-PDF notes file exists, creating the full layout if not:
---`notes_directory/<stem>/` with `<stem>-note.org` and `index.org` (the index
---carries a `* Note` link to the notes file by :ID:). Idempotent — an existing
---notes file (located via `find_notes_file`) is returned untouched. Returns the
---notes file path.
---@param pdf_path string
---@param cfg OrgPdfNotesConfig
---@param agenda_files? OrgFile[]|string[]
---@return string notes_path
function PdfNotes.ensure_notes_layout(pdf_path, cfg, agenda_files)
  -- Reuse an existing notes file if one is already locatable.
  local found = PdfNotes.find_notes_file(pdf_path, cfg, agenda_files or {})
  if vim.fn.filereadable(found) == 1 then
    return found
  end
  local p = PdfNotes.notes_paths(pdf_path, cfg)
  local author = (cfg.author ~= nil and cfg.author ~= '') and cfg.author
    or (os.getenv('USER') or '')
  local date = os.date('%Y-%m-%d')
  if p.dir ~= '' then
    vim.fn.mkdir(p.dir, 'p')
  end
  local note_id = uuid_v4()
  vim.fn.writefile(note_file_lines(p.stem, note_id, author, date), p.note)
  if p.index then
    local index_id = uuid_v4()
    vim.fn.writefile(index_file_lines(p.stem, index_id, note_id, author, date), p.index)
  end
  return p.note
end

---Resolve a PDF reference (possibly bare/relative, possibly an org `[[file:..]]`
---link) to an absolute, readable path. Tries the value as-is, then each
---`pdf_directories` entry joined with the reference's tail.
---@param pdf string  raw `:PDF:` property value
---@param cfg OrgPdfNotesConfig
---@return string|nil path  absolute path, or nil if unresolvable
function PdfNotes.find_pdf(pdf, cfg)
  if not pdf or pdf == '' then
    return nil
  end
  -- Strip org link / quote wrappers: [[file:/p]] / file:/p / "/p"
  pdf = pdf:gsub('^%[%[', ''):gsub('%]%]$', '')
  pdf = pdf:gsub('^file:', '')
  pdf = vim.trim(pdf):gsub('^"', ''):gsub('"$', '')
  if pdf == '' then
    return nil
  end

  -- Absolute or cwd-relative path that already resolves.
  local expanded = vim.fn.expand(pdf)
  if vim.fn.filereadable(expanded) == 1 then
    return vim.fn.resolve(expanded)
  end

  -- Bare/relative filename -> search each pdf_directories entry.
  local tail = vim.fn.fnamemodify(expanded, ':t')
  for _, d in ipairs(cfg.pdf_directories or {}) do
    local base = vim.fn.expand(d)
    -- direct join (handles "sub/foo.pdf" as well as a file at the root)
    local candidate = vim.fn.resolve(vim.fn.fnamemodify(base .. '/' .. expanded, ':p'))
    if vim.fn.filereadable(candidate) == 1 then
      return candidate
    end
    -- recursive search by tail (a bare name nested deeper than the root)
    if tail ~= '' then
      local found = vim.fs.find(function(name)
        return name == tail
      end, { path = base, type = 'file', limit = 1 })
      if found[1] then
        return vim.fn.resolve(found[1])
      end
    end
  end
  return nil
end

---Resolve a PDF for a notes file that has no `:PDF:` property: derive the stem
---from the notes file's own basename and search `pdf_directories`.
---@param notes_file string  the org notes file (we use its stem)
---@param cfg OrgPdfNotesConfig
---@return string|nil path
function PdfNotes.find_pdf_for_notes(notes_file, cfg)
  local stem = vim.fn.fnamemodify(notes_file, ':t:r')
  -- The current layout names note files "<stem>-note.org"; strip the suffix so
  -- we search for the actual PDF ("<stem>.pdf"). Legacy "<stem>.org" already
  -- matches and is left untouched.
  if stem:sub(-5) == '-note' then
    stem = stem:sub(1, -6)
  end
  for _, d in ipairs(cfg.pdf_directories or {}) do
    local base = vim.fn.expand(d)
    local found = vim.fs.find(function(name)
      return name == stem .. '.pdf'
    end, { path = base, type = 'file', limit = 1 })
    if found[1] then
      return vim.fn.resolve(found[1])
    end
  end
  return nil
end

---Extract a short snippet from a headline's =#+begin_quote= block for the
---viewer to highlight. Takes the first non-empty quote line and keeps its first
---`limit` CHARACTERS (not bytes — `vim.fn.strcharpart` so CJK isn't split mid-
---character). Returns '' if the headline has no quote block.
---@param headline OrgHeadline
---@param limit? number  default 40
---@return string
function PdfNotes.quote_snippet(headline, limit)
  limit = limit or 40
  if not headline or not headline.get_lines then
    return ''
  end
  local in_quote = false
  local first_line = ''
  for _, raw in ipairs(headline:get_lines()) do
    -- Strip LEADING whitespace first: org indents blocks for alignment, so the
    -- #+begin_quote marker and the quote body may both be indented. Without
    -- this, an indented marker isn't detected and the snippet can carry leading
    -- spaces into the viewer's search (which then won't match a PDF line).
    local line = raw:gsub('^%s+', '')
    local low = line:lower()
    if low:match('^#%+begin_quote') then
      in_quote = true
    elseif low:match('^#%+end_quote') then
      break
    elseif in_quote then
      local trimmed = line:gsub('%s+$', '')
      if trimmed ~= '' and first_line == '' then
        first_line = trimmed
        break -- the viewer highlights a single line; the first one is enough
      end
    end
  end
  if first_line == '' then
    return ''
  end
  -- collapse internal runs of whitespace, then UTF-8-aware char slice
  first_line = first_line:gsub('%s+', ' ')
  return vim.fn.strcharpart(first_line, 0, limit)
end

---Build the viewer argv list for opening `pdf_path` at `page`, optionally
---asking the viewer to highlight `search_text` (sioyek: a follow-up `search`
---IPC command). Returns one or more commands to run in sequence.
---@param cfg OrgPdfNotesConfig
---@param pdf_path string  absolute path
---@param page string  page number ('' to omit)
---@param search_text? string  text to highlight ('' / nil to omit)
---@return string[][] cmds, string engine_name
function PdfNotes.build_command(cfg, pdf_path, page, search_text)
  local executable, adapter, engine_name = resolve_engine(cfg)
  return adapter.build({
    executable = executable,
    cfg = cfg,
    pdf_path = pdf_path,
    page = page or '',
    search_text = search_text or '',
  }), engine_name
end

---Launch the configured viewer at `pdf_path` (optionally `page`), optionally
---highlighting `search_text`. Async; errors surface via `utils.echo_error`.
---@param cfg OrgPdfNotesConfig
---@param pdf_path string  absolute path
---@param page? string
---@param search_text? string
function PdfNotes.open(cfg, pdf_path, page, search_text)
  page = page or ''
  local cmds, engine_name = PdfNotes.build_command(cfg, pdf_path, page, search_text)
  utils.echo_info(('Opening %s%s%s (%s)'):format(
    vim.fn.fnamemodify(pdf_path, ':t'),
    page ~= '' and (' p.' .. page) or '',
    (search_text and search_text ~= '') and (' “%s…”'):format(vim.fn.strcharpart(search_text, 0, 12)) or '',
    engine_name
  ))
  local function run(cmd)
    vim.system(cmd, { detach = true }, function(obj)
      if obj.code ~= 0 then
        local err = type(obj.stderr) == 'table' and table.concat(obj.stderr, '') or tostring(obj.stderr)
        vim.schedule(function()
          utils.echo_error(('Failed to open PDF (%s): %s'):format(cfg.viewer or engine_name, err))
        end)
      end
    end)
  end
  -- First command (open/focus the PDF) runs immediately.
  run(cmds[1])
  -- Any later commands (e.g. sioyek `search` IPC) are deferred briefly so the
  -- open IPC reaches the running instance and is processed first.
  for i = 2, #cmds do
    local cmd = cmds[i]
    vim.defer_fn(function()
      run(cmd)
    end, 150 * (i - 1))
  end
end

return PdfNotes
