-- Diagnostic script to check if FileHeadline is being created and filtered
-- Run this in nvim with :lua require('orgmode.files.file_headline_diagnostic').run()

local M = {}

function M.run()
  print("=== FileHeadline Diagnostic ===")

  -- Load the actual orgmode modules
  local Files = require('orgmode.files')
  local FileHeadline = require('orgmode.files.file_headline')
  local Search = require('orgmode.files.elements.search')

  -- Load files from agenda paths
  local config = require('orgmode.config')
  local files = Files:new({ paths = config.org_agenda_files }):load_sync(true)

  print("\n1. Checking files loaded:")
  for _, file in ipairs(files:all()) do
    print("  - " .. file.filename)
    local filetags = file:get_filetags()
    print("    FILETAGS: " .. table.concat(filetags, ", "))
  end

  print("\n2. Creating FileHeadline for each file:")
  for _, file in ipairs(files:all()) do
    local fh = FileHeadline:new(file)
    print("  File: " .. file.filename)
    print("    is_file_level: " .. tostring(fh.is_file_level))
    print("    get_tags(): " .. table.concat(fh:get_tags() or {}, ", "))
    print("    get_title(): " .. fh:get_title())
    print("    get_category(): " .. fh:get_category())
  end

  print("\n3. Testing search query 'TEST':")
  local search = Search:new('TEST')
  print("  Search term: " .. search.term)

  for _, file in ipairs(files:all()) do
    local fh = FileHeadline:new(file)
    local tags = fh:get_tags()

    print("  FileHeadline for " .. file.filename)
    print("    tags: " .. table.concat(tags or {}, ", "))

    -- Test search check
    local check_result = search:check({
      props = {},
      tags = tags,
      todo = '',
    })
    print("    search:check() result: " .. tostring(check_result))

    -- Test if it would be added to agenda
    if check_result then
      print("    ✓ Should appear in agenda results!")
    else
      print("    ✗ Would be filtered out")
    end
  end

  print("\n4. Testing regular headline search:")
  for _, file in ipairs(files:all()) do
    local headlines = file:apply_search(search, false)
    print("  File " .. file.filename .. " has " .. #headlines .. " matching headlines")
    for _, hl in ipairs(headlines) do
      print("    - " .. hl:get_title() .. " (tags: " .. table.concat(hl:get_tags(), ", ") .. ")")
    end
  end

  print("\n=== Recommendation ===")
  print("If FileHeadline test shows 'Should appear in agenda results!'")
  print("but still doesn't show when you run <leader>oam TEST:")
  print("  1. Run :OrgReload to reload orgmode Lua modules")
  print("  2. Restart nvim")
  print("  3. Check if lua/orgmode/files/file_headline.lua exists")
end

return M