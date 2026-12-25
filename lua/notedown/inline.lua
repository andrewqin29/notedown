-- Finds *emphasis*, `code`, links and other markup inside lines of text.
--
-- Neovim's markdown parser builds a separate syntax tree for the text of each
-- paragraph, heading and table cell. This module lists the root nodes of those trees,
-- for markdown.lua and images/find.lua to search. The list is cached until the note
-- changes.

local M = {}

local cache = setmetatable({}, { __mode = "k" }) -- keyed by scan (blocks.lua); a change to the note makes a new scan

local function roots(buf, scan)
  if cache[scan] then return cache[scan] end
  local list = {}
  local parser = vim.treesitter.get_parser(require("notedown.syntax_tree").flat(buf), "notedown", { error = false })
  if parser then
    parser:parse(true)
    local inline = parser:children().notedown_inline
    for _, tree in pairs(inline and inline:trees() or {}) do
      local root = tree:root()
      local first, _, last = root:range()
      list[#list + 1] = { root, first, last }
    end
  end
  cache[scan] = list
  return list
end

-- The root nodes whose lines contain at least one of the given strings.
function M.with(buf, scan, strings)
  local rows, any = {}, false
  for i, line in ipairs(scan.lines) do
    for _, text in ipairs(strings) do
      if line:find(text, 1, true) then
        rows[i - 1], any = true, true
        break
      end
    end
  end
  local found = {}
  if not any then return found end
  for _, root in ipairs(roots(buf, scan)) do
    for row = root[2], root[3] do
      if rows[row] then
        found[#found + 1] = root[1]
        break
      end
    end
  end
  return found
end

return M
