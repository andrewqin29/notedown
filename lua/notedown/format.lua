-- gq in a note ('formatexpr'): nvim's own wrapping, on the paragraphs and list items only.
-- Blocks' >> and << lines and what isn't markdown in them, fences, tables, headings and
-- footnotes stay as they are, as joining their lines would break them.
--
-- (gw doesn't ask 'formatexpr'.)

local M = {}

-- The start of a list item, whose other lines go under its text. ('formatlistpat' is what
-- lines wrapped on the screen are moved in by: blocks.lua.)
local ITEM = [[^\s*\%(\d\+[.)]\|[-*+]\)\s\+]]

-- The parts of the rows from first to last to wrap, each { first, last }: a list's items
-- are one each.
function M.parts(buf, first, last)
  local scan = require("notedown.blocks").scan(buf)
  local _, in_table = require("notedown.tables").find(scan)
  local footnotes = {}
  for _, def in ipairs(require("notedown.footnotes").read(scan).defs) do
    for row = def.row, def.last do footnotes[row] = true end
  end
  local parts, open = {}, nil
  for row = first, last do
    if scan.verbatim[row] or scan.fenced[row] or scan.box[row] or in_table[row] or footnotes[row]
      or scan.lines[row + 1]:find("^#+%s") then
      open = nil
    elseif open and not scan.lines[row + 1]:find("^%s*%d+[.)]%s") and not scan.lines[row + 1]:find("^%s*[-*+]%s") then
      open[2] = row
    else
      open = { row, row }
      parts[#parts + 1] = open
    end
  end
  return parts
end

function M.expr()
  -- (while typing, with 'textwidth': nvim's)
  if vim.fn.mode():find("^[iR]") then return 1 end
  local buf, first, count = vim.api.nvim_get_current_buf(), vim.v.lnum - 1, vim.v.count
  local parts = M.parts(buf, first, first + count - 1)
  local below = vim.api.nvim_buf_line_count(buf) - first - count
  local bo = vim.bo[buf]
  local expr, pattern, comments = bo.formatexpr, bo.formatlistpat, bo.comments
  -- (a bullet that's a comment to nvim isn't an item)
  bo.formatexpr, bo.formatlistpat, bo.comments = "", ITEM, "n:>"
  -- (nvim would count what's drawn before an item's text as part of its indent)
  require("notedown.render").clear(buf)
  local ok, problem = pcall(function()
    -- (from the bottom, so rows stay right)
    for i = #parts, 1, -1 do
      vim.cmd(("keepjumps normal! %dGgq%dG"):format(parts[i][1] + 1, parts[i][2] + 1))
    end
  end)
  bo.formatexpr, bo.formatlistpat, bo.comments = expr, pattern, comments
  if not ok then error(problem, 0) end
  vim.api.nvim_win_set_cursor(0, { math.max(1, vim.api.nvim_buf_line_count(buf) - below), 0 })
  return 0
end

return M
