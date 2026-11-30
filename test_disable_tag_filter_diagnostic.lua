-- Diagnostic script to check if DISABLE_TAG_FILTER property works for headlines
-- Run this in nvim with :lua require('test_disable_tag_filter_diagnostic').run()

local M = {}

function M.run()
  print("=== DISABLE_TAG_FILTER Diagnostic ===")

  -- Load the actual orgmode modules
  local Files = require('orgmode.files')
  local Headline = require('orgmode.files.headline')
  local Search = require('orgmode.files.elements.search')

  -- Load test file
  local config = require('orgmode.config')
  local files = Files:new({ paths = { '/Users/lemint/.local/share/nvim/lazy/orgmode/test_disable_tag_filter_feature.org' } }):load_sync(true)

  print("\n1. Checking test file loaded:")
  for _, file in ipairs(files:all()) do
    print("  - " .. file.filename)
    local filetags = file:get_filetags()
    print("    FILETAGS: " .. table.concat(filetags, ", "))
  end

  print("\n2. Testing headlines in file:")
  for _, file in ipairs(files:all()) do
    local headlines = file:get_headlines()
    print("  File: " .. file.filename)
    for i, hl in ipairs(headlines) do
      print("    Headline " .. i .. ": " .. hl:get_title())
      print("      Tags: " .. table.concat(hl:get_tags() or {}, ", "))

      -- Check DISABLE_TAG_FILTER property
      local disable_prop = hl:get_property('DISABLE_TAG_FILTER', false)
      if disable_prop then
        print("      DISABLE_TAG_FILTER: " .. (disable_prop == '' and '(empty - all disabled)' or disable_prop))

        -- Test should_filter_tags method
        local test_search_tags = {'PROJECT', 'WORK'}
        local should_filter = hl:should_filter_tags(test_search_tags)
        print("      should_filter_tags(PROJECT, WORK): " .. tostring(should_filter))

        if should_filter then
          print("      ✓ Should be filtered out in agenda!")
        else
          print("      ✗ Would appear in agenda")
        end
      else
        print("      DISABLE_TAG_FILTER: (not present)")
      end
    end
  end

  print("\n3. Testing search query 'PROJECT':")
  local search = Search:new('PROJECT')
  print("  Search term: " .. search.term)
  local search_tags = search:get_search_tags()
  print("  Search tags: " .. table.concat(search_tags, ", "))

  for _, file in ipairs(files:all()) do
    print("  File: " .. file.filename)
    local headlines = file:get_headlines()
    for i, hl in ipairs(headlines) do
      local tags = hl:get_tags()
      print("    Headline " .. i .. ": " .. hl:get_title())
      print("      tags: " .. table.concat(tags or {}, ", "))

      -- Test search check
      local check_result = search:check({
        props = hl:build_search_props(),
        tags = tags,
        todo = hl:get_todo() or '',
      })
      print("      search:check() result: " .. tostring(check_result))

      -- Test should_filter_tags
      local should_filter = hl:should_filter_tags(search_tags)
      print("      should_filter_tags(): " .. tostring(should_filter))

      -- Combined result
      if should_filter then
        print("      ✓ FILTERED OUT due to DISABLE_TAG_FILTER property")
      elseif check_result then
        print("      ✓ Should appear in agenda (matches search)")
      else
        print("      ✗ Would be filtered out (doesn't match search)")
      end
    end
  end

  print("\n=== Expected Behavior ===")
  print("Headline 1 (DISABLE_TAG_FILTER empty):")
  print("  - Has FILETAGS PROJECT, WORK")
  print("  - Should be FILTERED OUT when searching PROJECT or WORK")
  print("  - Because DISABLE_TAG_FILTER is empty (all tags disabled)")
  print("")
  print("Headline 2 (DISABLE_TAG_FILTER: PROJECT):")
  print("  - Has FILETAGS PROJECT, WORK")
  print("  - Should be FILTERED OUT when searching PROJECT")
  print("  - Should APPEAR when searching WORK")
  print("  - Because only PROJECT is disabled from filter")
  print("")
  print("Headline 3 (no DISABLE_TAG_FILTER):")
  print("  - Has FILETAGS PROJECT, WORK")
  print("  - Should APPEAR when searching PROJECT or WORK")
  print("  - Because no DISABLE_TAG_FILTER property (normal behavior)")
  print("")
  print("=== Recommendation ===")
  print("After verifying this diagnostic:")
  print("  1. Run :OrgReload to reload orgmode Lua modules")
  print("  2. Open agenda with <leader>oam PROJECT")
  print("  3. Verify that:")
  print("     - Headline 1 does NOT appear (filtered out)")
  print("     - Headline 2 does NOT appear (filtered out)")
  print("     - Headline 3 DOES appear (normal match)")
  print("  4. Open agenda with <leader>oam WORK")
  print("     - Headline 1 does NOT appear (filtered out)")
  print("     - Headline 2 DOES appear (WORK tag not disabled)")
  print("     - Headline 3 DOES appear (normal match)")
end

return M