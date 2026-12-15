local config = require('orgmode.config')
local ts_utils = require('orgmode.utils.treesitter')
---@type vim.treesitter.Query
local query = nil

local function get_indent_pad(linenr, bufnr)
  if config:should_indent(bufnr) then
    local headline = ts_utils.closest_headline_node({ linenr, 0 })
    if not headline then
      return 0
    end
    local _, level = headline:field('stars')[1]:end_()
    return level + 1
  end
  return 0
end

local function list_body_indent(item)
  -- The item has already been reindented, or lies outside the range.
  local indent = vim.fn.indent(item.line_nr)
  -- Tabs after the bullet expand relative to its new display column.
  return indent + vim.fn.strdisplaywidth(item.prefix, indent)
end

local function get_indent_for_match(matches, linenr, mode, bufnr)
  linenr = linenr or vim.v.lnum
  mode = mode or vim.fn.mode()
  local prev_linenr = vim.fn.prevnonblank(linenr - 1)
  local match = matches[linenr]
  local prev_line_match = matches[prev_linenr]

  if not match and not prev_line_match then
    return get_indent_pad(linenr, bufnr)
  end

  match = match or {}
  prev_line_match = prev_line_match or {}

  if match.type == 'headline' then
    -- We ensure we check headlines (even if a bit redundant) to ensure nothing else is checked below
    return 0
  end
  if match.type == 'fndef' then
    -- Footnote definitions should not be indented under headlines
    return 0
  end
  if match.type == 'listitem' then
    if linenr ~= match.line_nr then
      return list_body_indent(match)
    end
    return match.list_parent and list_body_indent(match.list_parent) or get_indent_pad(linenr, bufnr)
  end
  -- node type is nil while inserting!
  local is_inserting = (not match.type) or mode:match('^[iR]')
  if is_inserting and prev_line_match.type == 'listitem' and linenr - prev_linenr < 3 then
    -- While inserting, we also count the non-listitem line *after* a listitem as
    -- part of the listitem. Keep in mind that double empty lines end a list as
    -- per Orgmode syntax.
    return list_body_indent(prev_line_match)
  end
  if match.type == 'block' then
    return (match.list_parent and list_body_indent(match.list_parent) or 0) + match.indent
  end

  return get_indent_pad(linenr, bufnr)
end

-- Tree-sitter can flag valid LaTeX such as \end{bmatrix}^T. Errors confined
-- to math nodes still leave the surrounding Org structure usable for indenting.
---@param node TSNode
local function has_structural_error(node)
  if not node:has_error() then
    return false
  end
  local kind = node:type()
  if kind == 'ERROR' or node:missing() then
    return true
  end
  if kind == 'latex_env' or kind == 'inline_math_block' or kind == 'display_math_block' then
    return false
  end
  for child in node:iter_children() do
    if has_structural_error(child) then
      return true
    end
  end
  return false
end

local get_matches = ts_utils.memoize_by_buf_tick(function(bufnr)
  local tree = vim.treesitter.get_parser(bufnr, 'org', {}):parse()
  if not tree or not tree[1] then
    return false
  end
  local matches = {}
  local root = tree[1]:root()
  if has_structural_error(root) then
    return false
  end
  for _, node in query:iter_captures(root, bufnr, 0, -1) do
    local range = ts_utils.node_to_lsp_range(node)
    local type = node:type()

    local opts = {
      type = type,
      line_nr = range.start.line + 1,
      line_end_nr = range['end'].line,
    }

    if type == 'headline' then
      matches[range.start.line + 1] = opts
    end

    if type == 'listitem' or type == 'block' then
      local parent = node:parent()
      while parent and parent:type() ~= 'section' and parent:type() ~= 'listitem' do
        parent = parent:parent()
      end
      if parent and parent:type() == 'listitem' then
        opts.list_parent = matches[parent:start() + 1]
      end
    end

    if type == 'listitem' then
      -- Tree-sitter columns are byte offsets. Slice out just the marker and
      -- its spacing so leading tabs never contribute to the marker width.
      local content = node:named_child(1)
      local row, col = node:start()
      if content and content:start() == row then
        local _, content_col = content:start()
        opts.prefix = vim.api.nvim_buf_get_text(bufnr, row, col, row, content_col, {})[1]
      else
        opts.prefix = vim.treesitter.get_node_text(node:named_child(0), bufnr) .. ' '
      end

      for i = range.start.line, range['end'].line - 1 do
        matches[i + 1] = opts
      end
    end

    if type == 'block' then
      -- The header may move before we reach the first line of code.
      local parameter = node:field('parameter')[1]
      opts.block_ft = parameter and vim.treesitter.get_node_text(parameter, bufnr)
      -- Store block indentation relative to the list body, whose column
      -- will only be known after the enclosing items have been reindented.
      local new_header_indent = opts.list_parent and 0 or get_indent_pad(opts.line_nr, bufnr)
      -- Ensure the block footer is properly aligned with the header
      matches[range.start.line + 1] = vim.tbl_deep_extend('force', opts, {
        indent = new_header_indent,
      })
      matches[range['end'].line] = vim.tbl_deep_extend('force', opts, {
        indent = new_header_indent,
      })

      local content_indent_pad
      -- Only include the header line and the content. Do not include the footer in the loop.
      for i = range.start.line + 1, range['end'].line - 2 do
        local linenr = i + 1
        local line_content = vim.api.nvim_buf_get_lines(bufnr, linenr - 1, linenr, true)[1]
        -- If the line is blank, we should ignore it as `vim.fn.indent` will return a 0 indent for
        -- it which may be less indented than the header indentation. We shouldn't factor in blank
        -- lines for indentation.
        if not line_content:match('^$') then
          local curr_indent = vim.fn.indent(linenr)
          -- Correctly align the pad to the new header position if it was underindented
          local new_indent_pad = new_header_indent - curr_indent
          -- If the current content indentaion is less than the new header indent we want to increase all of the
          -- content by the largest difference in indentation between a given content line and the new header indent.
          if curr_indent < new_header_indent then
            content_indent_pad = math.max(new_indent_pad, content_indent_pad or 0)
          else
            -- If the current content indentation is more than the new header indentation, but it was the current
            -- content indentation was less than the current header indent then we want to add some indentation onto
            -- the content by the largest negative difference (meaning -1 > -2 > -3 so take -1 as the pad).
            --
            -- We do a check for 0 here as we don't want to do a max of neg number against 0. 0 will always win. As
            -- such if the current pad is 0 just set to the new calculated pad.
            if not content_indent_pad then
              content_indent_pad = new_indent_pad
            else
              content_indent_pad = math.max(new_indent_pad, content_indent_pad)
            end
          end
        end
      end
      -- If any of the content is underindented relative to the header and footer, we need to indent all of the
      -- content until the most underindented content is equal in indention to the header and footer.
      --
      -- Only loop the content.
      for i = range.start.line + 1, range['end'].line - 2 do
        matches[i + 1] = vim.tbl_deep_extend('force', opts, {
          indent = vim.fn.indent(i + 1) + (content_indent_pad or 0),
        })
      end
    elseif type == 'paragraph' or type == 'drawer' or type == 'property_drawer' or type == 'fndef' then
      for i = range.start.line, range['end'].line - 1 do
        matches[i + 1] = opts
      end
    end
  end

  return matches
end)

local function indentexpr(linenr, bufnr)
  linenr = linenr or vim.v.lnum
  local mode = vim.fn.mode()
  query = query or vim.treesitter.query.get('org', 'org_indent')

  bufnr = bufnr or vim.api.nvim_get_current_buf()

  -- The buffer might be invalid, which can happen, if the function is implicitly called through
  -- refile operations. In this case we fallback to autoindent.
  if bufnr == -1 or not vim.api.nvim_buf_is_valid(bufnr) then
    return -1
  end

  local matches = get_matches(bufnr)
  if not matches then
    return -1
  end

  local new_indent = get_indent_for_match(matches, linenr, mode, bufnr)
  local match = matches[linenr]

  local block_ft = match and match.block_ft
  if block_ft and block_ft ~= vim.bo.filetype and linenr > match.line_nr and linenr < match.line_end_nr then
    -- Only call simple zero-argument functions. Passing a full expression
    -- such as GetJSONIndent(v:lnum) as a function name can return a bogus 0.
    local expr = vim.filetype.get_option(block_ft, 'indentexpr') --[[@as string]]
    local fn = expr and expr:match('^([%w_#]+)%(%)$')
    if fn then
      local buf_shiftwidth = vim.bo.shiftwidth
      vim.bo.shiftwidth = vim.filetype.get_option(block_ft, 'shiftwidth')
      local ok, block_indent = pcall(vim.fn[fn])
      vim.bo.shiftwidth = buf_shiftwidth
      if ok and type(block_indent) == 'number' and block_indent >= 0 then
        new_indent = math.max(block_indent, vim.fn.indent(match.line_nr))
      end
    end
  end
  return new_indent
end

local function foldtext()
  local line = vim.fn.getline(vim.v.foldstart)

  if config:hide_leading_stars(vim.api.nvim_get_current_buf()) then
    line = vim.fn.substitute(line, '\\(^\\*\\+\\)', '\\=repeat(" ", len(submatch(0))-1) . "*"', '') or ''
  end

  if vim.opt.conceallevel:get() > 0 and string.find(line, '[[', 1, true) then
    line = string.gsub(line, '%[%[(.-)%]%[?(.-)%]?%]', function(link, text)
      if text == '' then
        return link
      else
        return text
      end
    end)
  end

  return line .. config.org_ellipsis
end

return {
  indentexpr = indentexpr,
  foldtext = foldtext,
}
