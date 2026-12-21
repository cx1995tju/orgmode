-- Build the directory tree from the paths of matched headlines.
---@param roots OrgHeadline[] Already ordered by the agenda sorting strategy
---@param include_single? boolean Keep the directory even for a single matching file
local function build_file_tree(roots, include_single)
  local files, by_filename = {}, {}
  for _, headline in ipairs(roots) do
    local filename = rawget(headline, '_filename') or headline.file.filename
    local file = by_filename[filename]
    if not file then
      file = { name = vim.fs.basename(filename), filename = filename, roots = {} }
      by_filename[filename] = file
      table.insert(files, file)
    end
    table.insert(file.roots, headline)
  end
  if #files == 1 and not include_single then
    if files[1].name == 'index.org' then
      return { children = {}, index_file = files[1] }
    end
    return nil
  end

  local directories = {}
  local tree = { children = {} }

  local function directory(path)
    if directories[path] then
      return directories[path]
    end
    local parent_path = vim.fs.dirname(path)
    local parent = path == parent_path and tree or directory(parent_path)
    local node = { path = path, name = path == parent_path and path or vim.fs.basename(path), children = {} }
    directories[path] = node
    table.insert(parent.children, node)
    return node
  end

  for _, file in ipairs(files) do
    local parent = directory(vim.fs.dirname(file.filename))
    parent.has_files = true
    if file.name == 'index.org' then
      parent.index_file = file
    else
      table.insert(parent.children, file)
    end
  end

  -- Start at the deepest directory shared by these files.
  while not tree.index_file and #tree.children == 1 and tree.children[1].children do
    tree = tree.children[1]
  end

  return tree
end

return build_file_tree
