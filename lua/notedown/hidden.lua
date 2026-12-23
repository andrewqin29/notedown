-- Handles long lines that are displayed as something shorter, such as a table row or a
-- paragraph with math.
--
-- Neovim wraps a line by its typed length, even where text is hidden, so drawing over
-- it would leave blank rows. Instead we hide the whole line and show its replacement as
-- virtual lines attached to a visible line nearby.

local M = {}

-- Whether the row before `first` and the row after `last` are always visible, so that
-- virtual lines can be attached to them. The end of a block, a table row and an image's
-- row don't count: they may be hidden, or have virtual lines of their own.
function M.beside(buf, scan, first, last)
  local images = require("notedown.images.find").rows(buf)
  local _, in_table = require("notedown.tables").find(scan)
  local function shows(row)
    local line = scan.lines[row + 1]
    return row >= 0 and line ~= nil and not line:find("^ *<<%s*$") and not images[row] and not in_table[row]
  end
  return shows(first - 1), shows(last + 1)
end

-- Returns a function that takes the cursor's row (which is always shown) and returns
-- the marks { row, col, opts } that hold the virtual lines. `at` has:
--
--   first, last    the range of rows
--   hidden         for each row, whether its line is hidden
--   lines          for each hidden row, the virtual lines to show instead
--   top, bottom    optional virtual lines above and below the whole range
--   before, after  whether the rows on either side are visible; if every row in
--                  the range is hidden, at least one of these must be true
--
-- Virtual lines are attached to the visible line above them, or if there is none, to
-- the one below. In the line above they go at its end, so that they come after any
-- virtual lines of its own, such as a theorem title's.
local LINE_END = 1e6

function M.placer(at)
  return function(cursor)
    local out, lines, anchor = {}, { at.top }, nil
    local function put(row, above, col)
      if #lines > 0 then
        out[#out + 1] = { row = row, col = col or 0, opts = { virt_lines = lines, virt_lines_above = above } }
      end
      lines = {}
    end
    for row = at.first, at.last do
      if at.hidden[row] and row ~= cursor then
        vim.list_extend(lines, at.lines[row])
      else
        if anchor or not at.before or at.top then put(anchor or row, not anchor) else put(at.first - 1, false, LINE_END) end
        anchor = row
      end
    end
    lines[#lines + 1] = at.bottom
    if anchor then
      put(anchor, false)
    elseif at.before then
      put(at.first - 1, false, LINE_END)
    else
      put(at.last + 1, true)
    end
    return out
  end
end

-- Hides the lines and adds their virtual lines, using `add` from render.lua.
function M.add(at, add)
  local place = M.placer(at)
  local any = false
  for row = at.first, at.last do
    if at.hidden[row] then
      any = true
      add(row, 0, true, { end_row = row, end_col = at.ends[row], conceal_lines = "" })
    end
  end
  for _, mark in ipairs(place()) do
    -- If any line is hidden, the marks depend on where the cursor is.
    add(mark.row, mark.col, any and { at.first, at.last } or false, mark.opts)
  end
  if any then add(at.first, 0, { at.first, at.last }, {}, place) end
end

return M
