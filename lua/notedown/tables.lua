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
-- else left. A table ends at a line without a |. A | inside $math$ is math, and
-- \| is a | in the text.
--
-- Columns are as wide as what shows in them. A table wider than the window has
-- its widest ones cut short, with a …. The row under the cursor shows as typed.
--
-- Nvim wraps a line by what's typed, hidden or not, so a row is drawn over its
-- line only if that fits in the window. The line of a longer one is hidden, and
-- the row is a virtual line by one that isn't.

local blocks = require("notedown.blocks")
local layout = require("notedown.images.layout")
local store = require("notedown.images.store")
local terminal = require("notedown.images.terminal")

local M = {}

local BORDER, HEAD = "NotedownTableBorder", "NotedownTableHead"
local PICTURE = "\u{f03e} "

-- The $math$ in a line, as { from, to } bytes, from 1: no space inside the $s,
-- and no digit after them ("$5 or $6" isn't math).
local function math_in(line)
  local list, start = {}, 1
  while true do
    local from = line:find("$", start, true)
    if not from then return list end
    local to = line:sub(from - 1, from - 1) ~= "\\" and line:find("^[^%s$]", from + 1) and line:find("$", from + 1, true)
    if to and not line:sub(to - 1, to - 1):find("%s") and not line:find("^%d", to + 1) then
      list[#list + 1] = { from, to }
      start = to + 1
    else
      start = from + 1
    end
  end
end

-- A row's cells, as { from, to } bytes, from 1, without the space around them.
local function split(line)
  local bars, math, at = {}, math_in(line), 1
  local pos = 1
  while pos <= #line do
    if math[at] and pos == math[at][1] then
      pos, at = math[at][2], at + 1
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
        local cells = split(scan.lines[found.last + 2])
        if not cells then break end
        found.last = found.last + 1
        found.cells[found.last] = cells
      end
      for r = found.first, found.last do rows[r] = found end
      list[#list + 1] = found
      row = found.last
    end
    row = row + 1
  end
  return list, rows
end

-- What markdown's parser finds in a cell's text: { from, to, group, conceal }
-- each, bytes from 1.
local parsed = require("notedown.memo")(function(text)
  local out = {}
  local ok, query = pcall(vim.treesitter.query.get, "notedown_inline", "highlights")
  if not ok or not query then return out end
  local root = vim.treesitter.get_string_parser(text, "notedown_inline"):parse()[1]:root()
  for id, node, metadata in query:iter_captures(root, text) do
    local name = query.captures[id]
    local _, _, from, _, _, to = node:range(true)
    local conceal = metadata.conceal or metadata[id] and metadata[id].conceal
    local colors = not name:find("^_") and name ~= "spell" and name ~= "nospell" and name ~= "conceal"
    out[#out + 1] = { from + 1, to, colors and "@" .. name .. ".notedown_inline" or nil, conceal }
  end
  return out
end)

-- A cell as it shows: pieces { text, groups, width }, and their width. marks are
-- the ones other parts of notedown have for the row; picture gives what shows
-- the math, or nil to leave it as typed.
local function render(line, cell, head, marks, picture)
  local from, to = cell[1], cell[2]
  local text = line:sub(from, to)
  if text == "" then return {}, 0 end
  local groups, hidden, instead = {}, {}, {}
  for i = 1, #text do groups[i] = head and { HEAD } or {} end
  local function color(a, b, group)
    for i = math.max(a, 1), math.min(b, #text) do groups[i][#groups[i] + 1] = group end
  end
  local function replace(a, b, piece)
    if a < 1 or b > #text then return end
    for i = a, b do hidden[i], instead[i] = true, nil end
    instead[a] = piece
  end

  for _, found in ipairs(parsed(text)) do
    if found[3] then color(found[1], found[2], found[3]) end
    if found[4] then replace(found[1], found[2], found[4] ~= "" and { found[4] } or nil) end
  end
  for _, mark in ipairs(marks) do
    local a, b = mark.col + 2 - from, (mark.opts.end_col or 0) + 1 - from
    if mark.opts.hl_group then color(a, b, mark.opts.hl_group) end
    local shown = mark.opts.virt_text and mark.opts.virt_text[1]
    if mark.typed and b >= a then replace(a, b, shown and { shown[1], shown[2] } or nil) end
  end
  for at in text:gmatch("()\\|") do replace(at, at, nil) end
  for at in text:gmatch("()!%[[^%]]*%]%b()") do replace(at, at, { PICTURE, "NotedownImageAnchor" }) end
  for _, span in ipairs(math_in(text)) do
    for i = span[1], span[2] do hidden[i], instead[i] = nil, nil end
    local shown = picture(text:sub(span[1] + 1, span[2] - 1))
    if shown then replace(span[1], span[2], shown) end
  end

  local pieces, width = {}, 0
  local function put(piece_text, piece_groups, piece_width)
    local last = pieces[#pieces]
    if last and not last[3] and not piece_width and vim.deep_equal(last[2], piece_groups) then
      last[1] = last[1] .. piece_text
    else
      pieces[#pieces + 1] = { piece_text, piece_groups, piece_width }
    end
  end
  for i = 1, #text do
    local piece = instead[i]
    if piece then
      local all = piece[3] and {} or vim.list_slice(groups[i])
      if piece[2] then all[#all + 1] = piece[2] end
      put(piece[1], all, piece[3])
    elseif not hidden[i] then
      put(text:sub(i, i), groups[i])
    end
  end
  for _, piece in ipairs(pieces) do
    piece[3] = piece[3] or vim.api.nvim_strwidth(piece[1])
    width = width + piece[3]
  end
  return pieces, width
end

-- The pieces cut to a width, the last column of it a ….
local function cut(pieces, width)
  local out, left = {}, width - 1
  for _, piece in ipairs(pieces) do
    if piece[3] <= left then
      out[#out + 1] = piece
      left = left - piece[3]
    else
      if #piece[1] == vim.fn.strchars(piece[1]) or not piece[1]:find("\u{10EEEE}", 1, true) then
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
local function draw(scan, found, room, marks, picture)
  local cells, widths = {}, {}
  for i in ipairs(found.align) do widths[i] = 1 end
  for row = found.first, found.last do
    if row ~= found.first + 1 then
      cells[row] = {}
      for i in ipairs(found.align) do
        local cell = found.cells[row][i]
        local pieces, width = {}, 0
        if cell then
          pieces, width = render(scan.lines[row + 1], cell, row == found.first, marks[row] or {}, picture)
        end
        cells[row][i] = { pieces, width }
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
      local pieces, width = cell[1], cell[2]
      if width > widths[i] then pieces, width = cut(pieces, widths[i]) end
      local space, align = widths[i] - width, found.align[i]
      local before = align == "right" and space or align == "center" and math.floor(space / 2) or 0
      if before > 0 then line[#line + 1] = { (" "):rep(before) } end
      for _, piece in ipairs(pieces) do line[#line + 1] = { piece[1], #piece[2] > 0 and piece[2] or nil } end
      if space > before then line[#line + 1] = { (" "):rep(space - before) } end
      line[#line + 1] = { i < #list and " │ " or " │", BORDER }
    end
    shown[row] = line
  end
  return shown
end

-- The images of math in each buffer's tables, for M.keep.
local used = {}

-- Called by render.lua on every render, after the other parts. columns is the
-- window's, for text; by_row, the other parts' marks on tables' rows, which
-- aren't drawn if they'd replace text; editing, the row being typed on in insert
-- mode, whose table's math isn't made into images yet; again draws the note again.
-- Whether there's math left for when that ends.
function M.marks(buf, scan, add, columns, by_row, editing, again)
  local images, unfinished = {}, false
  used[buf] = images
  for _, found in ipairs(M.find(scan)) do
    local typing = editing and editing >= found.first and editing <= found.last
    local indent = scan.indent[found.first] or 0

    local function picture(tex)
      if not terminal.supported(again) then return nil end
      if typing then
        unfinished = true
        return nil
      end
      local image = store.get({ kind = "inline", text = vim.trim(tex) }, columns, again)
      if image.state ~= "ready" then return nil end
      local width, height = store.size(image, layout.MAX, 1, true)
      images[#images + 1] = { image, width, height }
      return { layout.placeholders(width, height)[1], store.show(image, width, height), width }
    end

    local shown = draw(scan, found, columns - indent, by_row, picture)
    local callouts = blocks.callouts(scan, found.first)
    local function virtual(line)
      if #callouts == 0 then return line end
      return layout.in_callouts(callouts, vim.list_extend({ { (" "):rep(indent) } }, line))
    end

    local wide, any_wide, all_wide = {}, false, true
    for row = found.first, found.last do
      wide[row] = vim.api.nvim_strwidth(scan.lines[row + 1]) > columns - indent
      any_wide, all_wide = any_wide or wide[row], all_wide and wide[row]
    end
    -- With every line hidden, the rows go by a blank line before or after; with
    -- neither, the first stays, and the lines it wraps onto are blank.
    local before = found.first > 0 and not scan.lines[found.first]:find("%S")
    local after = scan.lines[found.last + 2] and not scan.lines[found.last + 2]:find("%S")
    if all_wide and not before and not after or found.first == 0 then wide[found.first] = false end

    -- The virtual lines, with the cursor on the row, if it is: each by the line
    -- before it in the table that shows, or else the one after it.
    local function virtual_lines(cursor)
      local out, lines, anchor = {}, { virtual(shown.top) }, nil
      local function put(row, above)
        if #lines > 0 then
          out[#out + 1] = { row = row, col = 0, opts = { virt_lines = lines, virt_lines_above = above } }
        end
        lines = {}
      end
      for row = found.first, found.last do
        if wide[row] and row ~= cursor then
          lines[#lines + 1] = virtual(shown[row])
        else
          put(anchor or row, not anchor)
          anchor = row
        end
      end
      lines[#lines + 1] = virtual(shown.bottom)
      if anchor then
        put(anchor, false)
      elseif before then
        put(found.first - 1, false)
      else
        put(found.last + 1, true)
      end
      return out
    end

    for _, mark in ipairs(virtual_lines()) do
      -- (with hidden lines, which line they're by depends on the cursor's)
      add(mark.row, 0, any_wide and { found.first, found.last } or false, mark.opts)
    end
    if any_wide then add(found.first, 0, { found.first, found.last }, {}, virtual_lines) end
    for row = found.first, found.last do
      local line = scan.lines[row + 1]
      if wide[row] then
        add(row, 0, true, { end_row = row, end_col = #line, conceal_lines = "" })
      else
        add(row, 0, true, {
          end_col = #line,
          conceal = "",
          virt_text = shown[row],
          virt_text_win_col = indent,
          hl_mode = "combine",
        })
      end
    end
  end
  return unfinished
end

-- The terminal may have dropped the math's images: send those again. Called on
-- every draw.
function M.keep(buf)
  for _, image in ipairs(used[buf] or {}) do
    if not image[1].sent and image[1].state == "ready" then store.show(image[1], image[2], image[3]) end
  end
end

vim.api.nvim_create_autocmd("BufWipeout", {
  group = vim.api.nvim_create_augroup("notedown.tables", { clear = true }),
  callback = function(ev) used[ev.buf] = nil end,
})

return M
