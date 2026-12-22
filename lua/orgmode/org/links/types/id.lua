local utils = require('orgmode.utils')

---@class OrgLinkId:OrgLinkType
---@field private files OrgFiles
---@field private links OrgLinks
local OrgLinkId = {}
OrgLinkId.__index = OrgLinkId

---@param opts { files: OrgFiles, links: OrgLinks }
function OrgLinkId:new(opts)
  return setmetatable({ files = opts.files, links = opts.links }, OrgLinkId)
end

function OrgLinkId:get_name()
  return 'id'
end

-- A newly copied ID may exist only in an unsaved buffer. Check such buffers
-- before the on-disk index, which may also have stale headline line numbers.
function OrgLinkId:_resolve(id)
  local modified = {}
  local key = id:lower()
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].filetype == 'org' and vim.bo[buf].modified then
      local file = self.files:load_file_sync(vim.api.nvim_buf_get_name(buf))
      if file then
        modified[file.filename] = true
        if (file:get_property('ID') or ''):lower() == key then
          return file.filename, 1
        end
        for _, headline in ipairs(file:get_headlines()) do
          if (headline:get_property('ID', false) or ''):lower() == key then
            return file.filename, headline:get_range().start_line
          end
        end
      end
    end
  end

  local index = self.files.index
  if index and index.data then
    local path, line = index:find_by_property('id', id)
    if path and not modified[path] and vim.fn.filereadable(path) == 1 then
      return path, line or 1
    end
    return
  end

  local files = self.files:find_files_with_property('id', id)
  if #files > 0 then
    if #files > 1 then
      utils.echo_warning(string.format('Multiple files found with id: %s, jumping to first one found', id))
    end
    return files[1].filename, 1
  end

  local headlines = self.files:find_headlines_with_property('id', id)
  if #headlines > 1 then
    utils.echo_warning(string.format('Multiple headlines found with id: %s', id))
  elseif #headlines == 1 then
    return headlines[1].file.filename, headlines[1]:get_range().start_line
  end
end

---@param link string
---@return boolean
function OrgLinkId:follow(link)
  local value = link:match('^id:(.+)$')
  if not value then
    return false
  end
  local id, target = value:match('^(.-)::(.+)$')
  local path, line = self:_resolve(id or value)
  if not path then
    utils.echo_warning('No file or headline found with id: ' .. (id or value))
    return true
  end

  utils.goto_file_line(path, line)
  if target then
    -- Match literal anchors (including punctuation) before trying a heading,
    -- custom ID or line number. Never run the search in the source buffer.
    local pattern = [[\V\C<<]] .. vim.fn.escape(target, [[\]]) .. '>>'
    if vim.fn.search(pattern, 'cw') == 0 then
      self.links:follow('file:' .. path .. '::' .. target)
    end
  end
  vim.cmd('normal! zvzz')
  return true
end

---@return string[]
function OrgLinkId:autocomplete(_)
  return {}
end

return OrgLinkId
