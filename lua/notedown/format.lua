-- Makes gq safe in notes, through 'formatexpr'. Neovim does the wrapping, but only on
-- paragraphs and list items. Tags, code, tables, headings and footnotes are left alone,
-- since joining their lines would break them.
--
-- gw ignores 'formatexpr', so it isn't covered.

local M = {}

-- Matches the start of a list item, so that its other lines are indented to its text.
-- ('formatlistpat' normally holds the pattern for on-screen wrapping, from block_marks.lua.)
local ITEM = [[^\s*\%(\d\+[.)]\|[-*+]\)\s\+]]

-- Splits the rows from first to last into the ranges to wrap, each { first, last }.
-- Every list item is its own range.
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
  -- While typing with 'textwidth' set, let Neovim wrap.
  if require("notedown.util").is_typing() then return 1 end
  local buf, first, count = vim.api.nvim_get_current_buf(), vim.v.lnum - 1, vim.v.count
  local parts = M.parts(buf, first, first + count - 1)
  local below = vim.api.nvim_buf_line_count(buf) - first - count
  local bo = vim.bo[buf]
  local expr, pattern, comments = bo.formatexpr, bo.formatlistpat, bo.comments
  -- Neovim's 'comments' would treat bullets as comments instead of list items.
  bo.formatexpr, bo.formatlistpat, bo.comments = "", ITEM, "n:>"
  -- Clear our drawings, or Neovim counts text drawn before an item as part of its
  -- indent.
  require("notedown.render").clear(buf)
  local ok, problem = pcall(function()
    -- Go from the bottom up, so that the row numbers above stay valid.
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
