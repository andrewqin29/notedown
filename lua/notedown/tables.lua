-- Tables:
--
--   | Group | Order |            ┌───────┬───────┐
--   |--|--:|                     │ Group │ Order │
--   | *D₈* | 8 |         as      ├───────┼───────┤
--   | Z/6Z | 6 |                 │ D₈    │     8 │
--                                │ Z/6Z  │     6 │
--                                └───────┴───────┘
--
-- The second line aligns the columns: --: right, :-: center, anything else left. Colons
-- around the whole line, as in :|--|--:|:, center the table. \| is a literal |, and a |
-- inside $math$ or `code` doesn't split a cell.
--
-- If the table is wider than the window, its widest columns are cut short with …. The
-- row under the cursor shows as typed.
--
-- A row is drawn over its line if the line fits in the window. If not, the line is
-- hidden and the row is shown as a virtual line (hidden.lua).

local blocks = require("notedown.blocks")
local hidden = require("notedown.hidden")
local pieces = require("notedown.pieces")
local terminal = require("notedown.images.terminal")

local M = {}

local BORDER, HEAD = "NotedownTableBorder", "NotedownTableHead"

-- Splits a row into cells, each { from, to } in bytes from 1, without the spaces around
-- them.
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

-- If this is a table's second line, returns the columns' alignments and whether the
-- table is centered.
local function alignments(line)
  if not line:find("|", 1, true) or not line:find("^ ? ? ?[|:%-][|:%-%s]*$") then return nil end
  local around = line:match("^%s*:%s*(|.*|)%s*:%s*$")
  line = around or line
  local list = {}
  for i, cell in ipairs(split(line) or {}) do
    local left, right = line:sub(cell[1], cell[2]):match("^(:?)%-+(:?)$")
    if not left then return nil end
    list[i] = right == ":" and (left == ":" and "center" or "right") or "left"
  end
  if #list > 0 then return list, around ~= nil end
end

local cache = setmetatable({}, { __mode = "k" }) -- keyed by scan (blocks.lua); a change to the note makes a new scan

-- Finds the note's tables, each { first, last, align, center, cells (by row) }. Also
-- returns which table each row belongs to. Rows start from 0.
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
    local align, center
    if line:find("|", 1, true) and line:find("^ ? ? ?[^%s#>]") and text(row) and text(row + 1) then
      align, center = alignments(scan.lines[row + 2])
    end
    local head = align and split(line)
    if head and #head == #align then
      local found = { first = row, last = row + 1, align = align, center = center, cells = { [row] = head } }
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

-- Cuts pieces to `width` columns, ending in ….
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

-- Narrows the widest columns until the table fits in `room`.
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

-- Draws a table as lines of virtual text: `top`, `bottom`, and one for each row.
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

-- Adds the marks for render.lua. Runs after the other parts, since cells include their
-- marks.
--
--   columns  the window's width
--   by_row   the other parts' marks on table rows
--   editing  the row being typed on in insert mode; math in that table isn't drawn yet
--   near     whether a row is near the window
--   again    draws the note again
--
-- Returns the table being typed in, if any, so that it can be drawn again afterwards.
function M.marks(buf, scan, add, columns, by_row, editing, near, again)
  local unfinished
  for _, found in ipairs(M.find(scan)) do
    local typing = editing and editing >= found.first and editing <= found.last
    if typing then unfinished = found end
    local indent = scan.indent[found.first] or 0
    local with_math = not typing and terminal.supported(again)
    local shown = draw(scan, found, columns - indent, by_row, function(row)
      return with_math and pieces.pictures(buf, row, columns, near, again) or function() end
    end)
    -- Not while typing in it, since the row being edited shows as typed, at the left.
    if found.center and not typing then
      local before = math.floor((columns - indent - vim.api.nvim_strwidth(shown.top[1][1])) / 2)
      if before > 0 then
        for _, line in pairs(shown) do table.insert(line, 1, { (" "):rep(before) }) end
      end
    end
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
    -- If every line is hidden, the virtual lines need a visible one beside the table.
    -- If there isn't any, keep the first row visible. Also if it's the first line of the note
    -- on Neovim 0.11, which draws rows twice after Ctrl-y if that's hidden.
    if all then at.before, at.after = hidden.beside(buf, scan, found.first, found.last) end
    local first = found.first == 0 and vim.fn.has("nvim-0.12") == 0
    if all and not at.before and not at.after or first then at.hidden[found.first] = false end

    hidden.keep(buf, at)
    hidden.add(at, add)
    for row, starts in pairs(at.kept or {}) do
      add(row, 0, { found.first, found.last }, { end_col = at.ends[row], conceal = "" })
      for i, col in ipairs(starts) do
        local shown_row = row + i - 1
        add(row, col, { found.first, found.last }, {
          virt_text = pieces.on_tint(scan.note[shown_row], shown[shown_row]),
          virt_text_win_col = indent,
          hl_mode = "combine",
        })
      end
    end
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
