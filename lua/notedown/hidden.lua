-- Lines longer than the window that show as something shorter: a table's row, a
-- paragraph with math. Nvim wraps a line by what's typed, hidden or not, so
-- drawn over its line it would leave blank rows, or break early. Instead the line
-- is hidden whole, and what it shows as is virtual lines by one that isn't.

local M = {}

-- Whether the rows before and after first to last always show, so virtual lines
-- can go by them: not the end of a block, a table's row, or an image's, which can
-- be hidden or have virtual lines of their own.
function M.beside(buf, scan, first, last)
  local images = require("notedown.images.find").rows(buf)
  local _, in_table = require("notedown.tables").find(scan)
  local function shows(row)
    local line = scan.lines[row + 1]
    return row >= 0 and line ~= nil and not line:find("^ *<<%s*$") and not images[row] and not in_table[row]
  end
  return shows(first - 1), shows(last + 1)
end

-- What gives the virtual lines for the rows first to last, as marks { row, col,
-- opts }, with the cursor on the row it's given, which shows (or on none). at:
--
--   first, last    the rows
--   hidden         by row, whether its line is hidden
--   lines          by row, what a hidden one shows as: a list of virtual lines
--   top, bottom    a virtual line before them all, and one after
--   before, after  whether the rows either side show; one has to, if all of
--                  these are hidden
--
-- They go by the line before them that shows, or else the one after.
--
-- (By the line before, they're put at its end: after the ones of its own that a
-- theorem's title has, which are at its start.)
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

-- The marks for those rows, by render.lua's add: the lines hidden, and the
-- virtual ones.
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
    -- (with hidden lines, which line they're by depends on the cursor's)
    add(mark.row, mark.col, any and { at.first, at.last } or false, mark.opts)
  end
  if any then add(at.first, 0, { at.first, at.last }, {}, place) end
end

return M
