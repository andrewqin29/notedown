-- Tables, written as in markdown, however roughly:
--
--   | Group | Order |            ┌───────┬───────┐
--   |--|--:|                     │ Group │ Order │
--   | *D₈* | 8 |         as      ├───────┼───────┤
--   | Z/6Z | 6 |                 │ D₈    │     8 │
--                                │ Z/6Z  │     6 │
--                                └───────┴───────┘
--
-- The second line says how each column is aligned: --: right, :-: centered,
-- else left. A table ends at a line without a |, or a list item, heading or quote. A |
-- inside $math$ or `code` is part of it, and \| is a | in the text. Cells beyond the first
-- line's are in columns of their own, without a heading.
--
-- Columns are as wide as what shows in them. A table wider than the window has
-- its widest ones cut short, with a …. The row under the cursor shows as typed.
--
-- A row is drawn over its line if that fits in the window, and otherwise in place
-- of it (hidden.lua).

local blocks = require("notedown.blocks")
local hidden = require("notedown.hidden")
local pieces = require("notedown.pieces")
local terminal = require("notedown.images.terminal")

local M = {}

local BORDER, HEAD = "NotedownTableBorder", "NotedownTableHead"

-- A row's cells, as { from, to } bytes, from 1, without the space around them.
local function split(line)
  local bars, math, at = {}, pieces.math(line), 1
  for from, _, _, to in line:gmatch("()(`+)(.-)%2()") do math[#math + 1] = { from, to - 1 } end
  table.sort(math, function(a, b) return a[1] < b[1] end)
  local pos = 1
  while pos <= #line do
    while math[at] and math[at][1] < pos do at = at + 1 end
    if math[at] and pos == math[at][1] then
      pos = math[at][2]
    else
      local char = line:sub(pos, pos)
      if char == "\\" then
        pos = pos + 1
      elseif char == "|" then
        bars[#bars + 1] = pos
      end
    end
    pos = pos + 1
  end
  if #bars == 0 then return nil end
  if line:sub(1, bars[1] - 1):find("%S") then table.insert(bars, 1, 0) end
  if line:sub(bars[#bars] + 1):find("%S") then bars[#bars + 1] = #line + 1 end
  local cells = {}
  for i = 1, #bars - 1 do
    local from, to = bars[i] + 1, bars[i + 1] - 1
    from = line:find("%S", from) or from
    if from > to then
      cells[i] = { from, from - 1 }
    else
      cells[i] = { from, from + #line:sub(from, to):gsub("%s+$", "") - 1 }
    end
  end
  return cells
end

-- The columns' alignments, if the line is a table's second.
local function alignments(line)
  if not line:find("|", 1, true) or not line:find("^ ? ? ?[|:%-][|:%-%s]*$") then return nil end
  local list = {}
  for i, cell in ipairs(split(line) or {}) do
    local left, right = line:sub(cell[1], cell[2]):match("^(:?)%-+(:?)$")
    if not left then return nil end
    list[i] = right == ":" and (left == ":" and "center" or "right") or "left"
  end
  return #list > 0 and list or nil
end

local cache = setmetatable({}, { __mode = "k" }) -- by scan (blocks.lua), made again after a change

-- The note's tables: { first, last, align, cells }, rows from 0, the cells of
-- each by row; and the table each row is in.
function M.find(scan)
  if cache[scan] then return cache[scan].list, cache[scan].rows end
  local list, rows = {}, {}
  cache[scan] = { list = list, rows = rows }
  local function text(row)
    return scan.lines[row + 1] and not scan.verbatim[row] and not scan.fenced[row] and not scan.box[row]
  end
  local row = 0
  while row < #scan.lines - 1 do
    local line = scan.lines[row + 1]
    local align = line:find("|", 1, true) and line:find("^ ? ? ?[^%s#>]") and text(row) and text(row + 1)
      and alignments(scan.lines[row + 2])
    local head = align and split(line)
    if head and #head == #align then
      local found = { first = row, last = row + 1, align = align, cells = { [row] = head } }
      while text(found.last + 1) do
        local next_line = scan.lines[found.last + 2]
        local cells = not next_line:find("^%s*[-*+]%s") and not next_line:find("^%s*%d+[.)]%s")
          and not next_line:find("^#+%s") and not next_line:find("^%s*>") and split(next_line)
        if not cells then break end
        found.last = found.last + 1
        found.cells[found.last] = cells
        for i = #align + 1, #cells do align[i] = "left" end
      end
      for r = found.first, found.last do rows[r] = found end
      list[#list + 1] = found
      row = found.last
    end
    row = row + 1
  end
  return list, rows
end

-- The pieces cut to a width, the last column of it a ….
local function cut(list, width)
  local out, left = {}, width - 1
  for _, piece in ipairs(list) do
    if piece[3] <= left then
      out[#out + 1] = piece
      left = left - piece[3]
    else
      if not piece.image then
        local text = ""
        for _, char in ipairs(vim.fn.split(piece[1], [[\zs]])) do
          local w = vim.api.nvim_strwidth(char)
          if w > left then break end
          text, left = text .. char, left - w
        end
        if text ~= "" then out[#out + 1] = { text, piece[2], vim.api.nvim_strwidth(text) } end
      end
      break
    end
  end
  out[#out + 1] = { "…", {}, 1 }
  local used = 0
  for _, piece in ipairs(out) do used = used + piece[3] end
  return out, used
end

-- Take columns from the widest until the table fits.
local function fit(widths, room)
  local total = 1
  for _, width in ipairs(widths) do total = total + width + 3 end
  while total > room do
    local widest = 1
    for i, width in ipairs(widths) do
      if width > widths[widest] then widest = i end
    end
    if widths[widest] <= 1 then return end
    widths[widest] = widths[widest] - 1
    total = total - 1
  end
end

local function rule(widths, left, middle, right)
  local parts = {}
  for i, width in ipairs(widths) do parts[i] = ("─"):rep(width + 2) end
  return { { left .. table.concat(parts, middle) .. right, BORDER } }
end

-- The table's lines as they show, each a list of virtual text: top, bottom, and
-- by row.
local function draw(scan, found, room, marks, pictures)
  local cells, widths = {}, {}
  for i in ipairs(found.align) do widths[i] = 1 end
  for row = found.first, found.last do
    if row ~= found.first + 1 then
      cells[row] = {}
      for i in ipairs(found.align) do
        local cell = found.cells[row][i]
        local list, width = {}, 0
        if cell then
          local line = scan.lines[row + 1]
          list, width = pieces.render(line, cell[1], cell[2], marks[row] or {}, pieces.math(line), pictures(row),
            row == found.first and HEAD or nil)
        end
        cells[row][i] = { list, width }
        widths[i] = math.max(widths[i], width)
      end
    end
  end
  fit(widths, room)

  local shown = { top = rule(widths, "┌", "┬", "┐"), bottom = rule(widths, "└", "┴", "┘") }
  shown[found.first + 1] = rule(widths, "├", "┼", "┤")
  for row, list in pairs(cells) do
    local line = { { "│ ", BORDER } }
    for i, cell in ipairs(list) do
      local shows, width = cell[1], cell[2]
      if width > widths[i] then shows, width = cut(shows, widths[i]) end
      local space, align = widths[i] - width, found.align[i]
      local before = align == "right" and space or align == "center" and math.floor(space / 2) or 0
      if before > 0 then line[#line + 1] = { (" "):rep(before) } end
      for _, piece in ipairs(shows) do line[#line + 1] = pieces.chunk(piece) end
      if space > before then line[#line + 1] = { (" "):rep(space - before) } end
      line[#line + 1] = { i < #list and " │ " or " │", BORDER }
    end
    shown[row] = line
  end
  return shown
end

-- Called by render.lua on every render, after the other parts. columns is the
-- window's, for text; by_row, the other parts' marks on tables' rows, which
-- aren't drawn if they'd replace text; editing, the row being typed on in insert
-- mode, whose table's math isn't made into images yet; near says whether a row is
-- near the window; again draws the note again. The table being typed in, if there
-- is one, to draw again when that ends.
function M.marks(buf, scan, add, columns, by_row, editing, near, again)
  local unfinished
  for _, found in ipairs(M.find(scan)) do
    local typing = editing and editing >= found.first and editing <= found.last
    if typing then unfinished = found end
    local indent = scan.indent[found.first] or 0
    local shows = not typing and terminal.supported(again)
    local shown = draw(scan, found, columns - indent, by_row, function(row)
      return shows and pieces.pictures(buf, row, columns, near, again) or function() end
    end)
    local callouts = blocks.callouts(scan, found.first)
    local function virtual(line) return pieces.in_callouts(callouts, indent, { line }) end

    local at = { first = found.first, last = found.last, top = virtual(shown.top)[1], bottom = virtual(shown.bottom)[1],
      hidden = {}, lines = {}, ends = {} }
    local all = true
    for row = found.first, found.last do
      local line = scan.lines[row + 1]
      at.hidden[row] = vim.api.nvim_strwidth(line) > columns - indent
      at.lines[row], at.ends[row] = virtual(shown[row]), #line
      all = all and at.hidden[row]
    end
    -- With every line hidden and nothing beside them to go by, the first stays,
    -- and the lines it wraps onto are blank.
    if all then at.before, at.after = hidden.beside(buf, scan, found.first, found.last) end
    if all and not at.before and not at.after or found.first == 0 then at.hidden[found.first] = false end

    hidden.add(at, add)
    for row = found.first, found.last do
      if not at.hidden[row] then
        add(row, 0, true, {
          end_col = at.ends[row],
          conceal = "",
          virt_text = pieces.on_tint(scan.note[row], shown[row]),
          virt_text_win_col = indent,
          hl_mode = "combine",
        })
      end
    end
  end
  return unfinished
end

return M
