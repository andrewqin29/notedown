-- Decides where an image goes, and returns the marks (extmarks) that show it:
--
--   over its text     which is hidden. If the image is taller, lines are added below it. If
--                     it's shorter, the remaining lines are hidden.
--   long lines        lines that wrap would leave blank rows. They are hidden, and the
--                     image goes over the lines that fit, or next to a line beside it.
--   below its text    if there's other text after it, or nothing next to long lines
--   in the line       if it's one row tall
--
-- Math, pictures, videos and diagrams on their own lines are centered. The note can put
-- pictures and videos on a side, and their caption, which is below, goes with them. In
-- callouts, added lines get the callout's background and bars. A box is drawn around the
-- image with line characters, and counts as part of it.
--
-- With the cursor on an image, its text shows instead. A picture then moves below its
-- line. Others leave their added lines blank, so that nothing around them moves. A
-- video is always below its text, so that it can be watched with the cursor on it.

local blocks = require("notedown.blocks")

local M = {}

-- Higher than notedown's other marks.
local PRIORITY = 10001

-- The most of the window's width that a caption can use.
local CAPTION_WIDTH = 0.8

-- Shown in a line of text when its formula is below the line.
local ICON = "\u{f0a9a} "

-- One cell of an image is this character, followed by a mark for its row and one for
-- its column. The protocol defines the list of marks.
local PLACEHOLDER = "\u{10EEEE}"
-- stylua: ignore
local MARKS = [[
  0305 030D 030E 0310 0312 033D 033E 033F 0346 034A 034B 034C 0350 0351 0352 0357 035B 0363
  0364 0365 0366 0367 0368 0369 036A 036B 036C 036D 036E 036F 0483 0484 0485 0486 0487 0592
  0593 0594 0595 0597 0598 0599 059C 059D 059E 059F 05A0 05A1 05A8 05A9 05AB 05AC 05AF 05C4
  0610 0611 0612 0613 0614 0615 0616 0617 0657 0658 0659 065A 065B 065D 065E 06D6 06D7 06D8
  06D9 06DA 06DB 06DC 06DF 06E0 06E1 06E2 06E4 06E7 06E8 06EB 06EC 0730 0732 0733 0735 0736
  073A 073D 073F 0740 0741 0743 0745 0747 0749 074A 07EB 07EC 07ED 07EE 07EF 07F0 07F1 07F3
  0816 0817 0818 0819 081B 081C 081D 081E 081F 0820 0821 0822 0823 0825 0826 0827 0829 082A
  082B 082C 082D 0951 0953 0954 0F82 0F83 0F86 0F87 135D 135E 135F 17DD 193A 1A17 1A75 1A76
  1A77 1A78 1A79 1A7A 1A7B 1A7C 1B6B 1B6D 1B6E 1B6F 1B70 1B71 1B72 1B73 1CD0 1CD1 1CD2 1CDA
  1CDB 1CE0 1DC0 1DC1 1DC3 1DC4 1DC5 1DC6 1DC7 1DC8 1DC9 1DCB 1DCC 1DD1 1DD2 1DD3 1DD4 1DD5
  1DD6 1DD7 1DD8 1DD9 1DDA 1DDB 1DDC 1DDD 1DDE 1DDF 1DE0 1DE1 1DE2 1DE3 1DE4 1DE5 1DE6 1DFE
  20D0 20D1 20D4 20D5 20D6 20D7 20DB 20DC 20E1 20E7 20E9 20F0 2CEF 2CF0 2CF1 2DE0 2DE1 2DE2
  2DE3 2DE4 2DE5 2DE6 2DE7 2DE8 2DE9 2DEA 2DEB 2DEC 2DED 2DEE 2DEF 2DF0 2DF1 2DF2 2DF3 2DF4
  2DF5 2DF6 2DF7 2DF8 2DF9 2DFA 2DFB 2DFC 2DFD 2DFE 2DFF A66F A67C A67D A6F0 A6F1 A8E0 A8E1
  A8E2 A8E3 A8E4 A8E5 A8E6 A8E7 A8E8 A8E9 A8EA A8EB A8EC A8ED A8EE A8EF A8F0 A8F1 AAB0 AAB2
  AAB3 AAB7 AAB8 AABE AABF AAC1 FE20 FE21 FE22 FE23 FE24 FE25 FE26 10A0F 10A38 1D185 1D186 1D187
  1D188 1D189 1D1AA 1D1AB 1D1AC 1D1AD 1D242 1D243 1D244
]]

local mark_list = {}
for code in MARKS:gmatch("%x+") do mark_list[#mark_list + 1] = vim.fn.nr2char(tonumber(code, 16)) end

-- The most cells an image can have in either direction.
M.MAX = #mark_list

function M.placeholders(width, height)
  local rows = {}
  for r = 1, height do
    local cells = {}
    for c = 1, width do cells[c] = PLACEHOLDER .. mark_list[r] .. mark_list[c] end
    rows[r] = table.concat(cells)
  end
  return rows
end

-- Whether there's text before the image on its first line, and after it on its last.
function M.around(item, lines)
  return lines[1]:sub(1, item.col):find("%S") ~= nil, lines[#lines]:sub(item.end_col + 1):find("%S") ~= nil
end

local function spaces(n) return (" "):rep(math.max(0, n)) end

-- The columns and rows that an item's box takes.
function M.frame(item)
  if item.boxed then return 4, 2 end
  return 0, 0
end

-- The rows that show an image, as virtual text, with its box if it has one.
local function drawn_rows(item, at)
  local rows = vim.tbl_map(function(row) return { { row, at.group } } end, M.placeholders(at.width, at.height))
  if not item.boxed then return rows end
  local border = "NotedownBoxBorder"
  for _, row in ipairs(rows) do
    table.insert(row, 1, { "│ ", border })
    row[#row + 1] = { " │", border }
  end
  local line = ("─"):rep(at.width + 2)
  table.insert(rows, 1, { { "┌" .. line .. "┐", border } })
  rows[#rows + 1] = { { "└" .. line .. "┘", border } }
  return rows
end

-- The width of the callouts' bars, in columns. `callouts` has the outermost first.
function M.bars(callouts) return #callouts > 0 and callouts[#callouts].at + blocks.BAR_WIDTH or 0 end

-- Puts an added line in callouts: their bars replace the first columns of the space
-- before the image, and the innermost one's background fills the window's width.
function M.in_callouts(callouts, line)
  local kind = callouts[#callouts].kind
  local tint = kind.text and { kind.bg, kind.text } or kind.bg
  local out, used = {}, 0
  for i, callout in ipairs(callouts) do
    -- One in a list item starts further right.
    if callout.at > used then out[#out + 1] = { spaces(callout.at - used), i == 1 and "Normal" or tint } end
    out[#out + 1] = { blocks.BAR .. " ", callout.kind.fg }
    used = callout.at + blocks.BAR_WIDTH
  end
  for i, chunk in ipairs(line) do
    local text, hl = chunk[1], chunk[2]
    if i == 1 and not hl then text = text:sub(used + 1) end
    out[#out + 1] = { text, hl and vim.iter({ tint, hl }):flatten():totable() or tint }
  end
  out[#out + 1] = { spaces(vim.o.columns), tint }
  return out
end

-- The marks for an item (find.lua), as { row, col, opts }, and whether they hide lines
-- that are wider than the window. `at` has:
--
--   lines          the text of its lines
--   width, height  its size in cells
--   group          the highlight group for its placeholders (store.lua)
--   columns        the width for text in the window
--   wraps          whether any of its lines wrap
--   fitting        how many lines, from the first, don't
--   typed          how many rows its text takes
--   before, after  whether lines can be added to the row before and after it
--   fits           whether its line surely fits in one row, with what notedown adds
--   callouts       the callouts it's in
--   tinted         whether its line has a background (in a callout or heading)
--   hidden         whether the cursor is on it, so that its text shows instead
--   caption        function(width) that returns the caption, as lines of
--                  { virtual text, width }
function M.marks(item, at)
  local marks = {}
  local function add(row, col, opts)
    opts.priority = opts.priority or PRIORITY
    opts.undo_restore = false
    opts.strict = false
    marks[#marks + 1] = { row, col, opts }
  end

  local before, after = M.around(item, at.lines)
  local alone = not before and not after
  local centered = alone and item.type ~= "heading"
  -- The column where something this wide starts: in the center, or as the picture says.
  local function column(width)
    if item.align == "left" then return item.left end
    local space = at.columns - width
    return math.max(0, item.align == "right" and space or math.floor(space / 2))
  end

  local rows, wide = drawn_rows(item, at), at.width + M.frame(item)
  local one_line = #at.lines == 1
  local in_line = #rows == 1 and one_line
  local stays = item.type == "picture" or item.type == "video"
  -- Hide the lines that wrap, and put the image over the ones before them or next to
  -- the row beside it.
  local hides = alone and at.wraps and item.type ~= "video" and ((at.fitting or 0) > 0 or at.before or at.after) and true or false
  if hides then in_line = false end
  local over = not in_line and (hides and at.fitting > 0 or not at.wraps and (not after or not one_line))
  local offset = centered and math.max(column(wide), M.bars(at.callouts)) or over and (item.title and M.bars(at.callouts) or item.col) or 0
  -- How many of the image's rows go over its text. The rest go below.
  local covering = over and math.min(#rows, hides and at.fitting or #at.lines) or in_line and 1 or 0
  if hides and at.hidden and not stays then covering = math.min(#rows, at.typed) end
  if item.type == "video" or item.type == "picture" and at.hidden then covering = 0 end
  local below = {}
  for r = covering + 1, #rows do
    below[#below + 1] = vim.list_extend({ { spaces(offset) } }, rows[r])
  end
  if at.caption then
    for _, line in ipairs(at.caption(math.max(1, math.floor(at.columns * CAPTION_WIDTH)))) do
      below[#below + 1] = vim.list_extend({ { spaces(column(line[2])) } }, line[1])
    end
  end
  -- The number of a formula goes at the right of its middle row, or below it if there's no room.
  local number = item.number and "(" .. item.number .. ")"
  local middle = math.ceil(#rows / 2)
  if number and offset + wide + 1 + #number > at.columns then
    below[#below + 1] = { { spaces(at.columns - #number) }, { number, "NotedownNumber" } }
  elseif number and middle > covering then
    local line = below[middle - covering]
    vim.list_extend(line, { { spaces(at.columns - #number - offset - wide) }, { number, "NotedownNumber" } })
  elseif number and not at.hidden then
    add(item.first + middle - 1, 0, { virt_text = { { number, "NotedownNumber" } }, virt_text_win_col = at.columns - #number,
      hl_mode = "combine" })
  end
  if at.hidden and not stays then below = vim.tbl_map(function() return { { "" } } end, below) end
  if #at.callouts > 0 then
    below = vim.tbl_map(function(line) return M.in_callouts(at.callouts, line) end, below)
  end
  if #below == 0 then below = nil end

  if at.hidden then
    if below then add(item.last, 0, { virt_lines = below }) end
    return marks, hides
  end

  if hides and covering == 0 then
    add(item.first, 0, { end_row = item.last, end_col = item.end_col, conceal_lines = "" })
    add(at.before and item.first - 1 or item.last + 1, 0, { virt_lines = below, virt_lines_above = not at.before })
    return marks, hides
  end

  if item.type == "video" then
    add(item.last, 0, { virt_lines = below })
    add(item.first, 0, { end_row = item.last, end_col = item.end_col, conceal = "" })
    add(item.first, 0, { virt_text = { { "  " } }, virt_text_pos = "overlay", hl_mode = "combine" })
    return marks
  end

  local whole = { end_row = item.last, end_col = item.end_col, conceal = "" }
  if in_line and at.fits and at.width <= item.end_col - item.col then
    -- Put it over the start of its text and hide the rest. If we added it to the line
    -- instead, Neovim would count both when wrapping, since it counts hidden text.
    add(item.first, item.col, {
      virt_text = rows[1],
      virt_text_pos = "overlay",
      hl_mode = at.tinted and "combine" or nil,
      end_col = item.end_col,
      invalidate = true,
    })
    add(item.first, item.col + at.width, { end_col = item.end_col, conceal = "" })
  elseif in_line then
    whole.virt_text = rows[1]
    whole.virt_text_pos = "inline"
    whole.virt_text_hide = true
    whole.invalidate = true
    if at.tinted then whole.hl_mode = "combine" end
    add(item.first, item.col, whole)
  elseif over then
    for r = 1, covering do
      local opts = r == 1 and whole or {}
      opts.virt_text = rows[r]
      opts.virt_text_win_col = offset
      if item.title then
        -- Use the title's background, not that of the text below.
        opts.virt_text = { { rows[r][1][1], { item.title.kind.bg, at.group } } }
      elseif #at.callouts > 0 then
        opts.hl_mode = "combine"
      end
      add(item.first + r - 1, r == 1 and item.col or 0, opts)
    end
    if covering < #at.lines then
      add(item.first + covering, 0, { end_row = item.last, conceal_lines = "" })
    end
    if below then add(item.first + covering - 1, 0, { virt_lines = below }) end
  else
    whole.virt_text = not alone and { { ICON, "NotedownImageAnchor" } } or nil
    whole.virt_text_pos = "inline"
    whole.virt_lines = below
    add(item.first, item.col, whole)
  end
  if item.block then
    -- Cover the >>, which a centered image leaves visible, but not the image itself if
    -- it's as wide as the window.
    local room = math.max(0, math.min(2, offset - M.bars(at.callouts)))
    add(item.first, 0, { virt_text = { { spaces(room) } }, virt_text_pos = "overlay", hl_mode = "combine",
      priority = PRIORITY + 1 })
  end
  return marks, hides
end

return M
