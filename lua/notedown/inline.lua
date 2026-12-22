-- The text of a note's paragraphs, headings and table cells, as nvim's markdown
-- parser reads it for what's inside a line (*emphasis*, `code`, links): the
-- root node of each, for finding things in (markdown.lua, images/find.lua).
-- Listed again only after a change.

local M = {}

local cache = setmetatable({}, { __mode = "k" }) -- by scan (blocks.lua), which is made again after a change

local function roots(buf, scan)
  if cache[scan] then return cache[scan] end
  local list = {}
  local parser = vim.treesitter.get_parser(buf, "markdown", { error = false })
  if parser then
    parser:parse(true)
    local inline = parser:children().markdown_inline
    for _, tree in pairs(inline and inline:trees() or {}) do
      local root = tree:root()
      local first, _, last = root:range()
      list[#list + 1] = { root, first, last }
    end
  end
  cache[scan] = list
  return list
end

-- The ones with a line that has any of the strings in it.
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
