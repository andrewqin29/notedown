-- Paragraphs and list items with inline $math$, longer than the window is wide.
-- Nvim would wrap them by the math as typed, much longer than it shows, so their
-- lines would end early. These are wrapped here instead, and justified like other
-- paragraphs (justify.lua; list items aren't), and drawn in place of the line,
-- which is hidden (hidden.lua).
--
-- With the cursor on it, the line shows as typed. One with a picture in it, or with
-- no line beside it that always shows, is left to nvim.

local blocks = require("notedown.blocks")
local hidden = require("notedown.hidden")
local justify = require("notedown.justify")
local pieces = require("notedown.pieces")
local theorems = require("notedown.theorems")
local terminal = require("notedown.images.terminal")

local M = {}

-- What a line's text can start after, in columns its other lines are moved in by.
local PREFIXES = { "^%s*[-*+]%s+%[[x-]%]%s", "^%s*%d+[.)]%s+", "^%s*%[[x-]%]%s", "^%s*[-*+]%s+", "^%s*" }

-- The groups of lines next to each other to draw: { first, last, before, after },
-- before and after as hidden.lua takes them; and by row, the math in each, as in
-- pieces.lua.
function M.find(buf, scan, columns, again)
  local formulas, other = {}, {}
  for _, item in ipairs(require("notedown.images.find").items(buf)) do
    local row = item.first
    if item.source.kind == "inline" and item.first == item.last then
      formulas[row] = formulas[row] or {}
      table.insert(formulas[row], { item.col + 1, item.end_col, item.source.text })
    else
      for r = item.first, item.last do other[r] = true end
    end
  end
  -- (a reference shows as other text than what's typed, too)
  for _, link in ipairs(require("notedown.links").list(buf, scan)) do
    if link.theorem then formulas[link.row] = formulas[link.row] or {} end
  end
  local groups, rows = {}, {}
  if next(formulas) == nil or columns < 20 or not terminal.supported(again) then return groups, rows end

  local _, in_table = require("notedown.tables").find(scan)
  -- (in the narrowest window it's in, which images are placed for)
  local narrowest = columns
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    local info = vim.fn.getwininfo(win)[1]
    narrowest = math.min(narrowest, info.width - info.textoff)
  end
  local function wraps(row)
    local line = scan.lines[row + 1]
    if not formulas[row] or other[row] or in_table[row] or scan.box[row] or line:find("^%s*[#>]") then return false end
    -- (a list is moved in, and what's hidden still counts when nvim wraps the line,
    -- beside what shows in its place)
    return vim.api.nvim_strwidth(line) + 4 >= narrowest - (scan.indent[row] or 0)
  end
  local row = 0
  while row < #scan.lines do
    if wraps(row) then
      local group = { first = row, last = row }
      while wraps(group.last + 1) do group.last = group.last + 1 end
      group.before, group.after = hidden.beside(buf, scan, group.first, group.last)
      if group.before or group.after then
        groups[#groups + 1] = group
        for r = group.first, group.last do rows[r] = formulas[r] end
      end
      row = group.last
    end
    row = row + 1
  end
  return groups, rows
end

-- The words of some pieces: { w, gap, space, pieces }, w and gap being the columns
-- it and the spaces after it take, and space those spaces' highlights. One wider
-- than fit is cut where it has to be.
local function words(list, fit)
  local out, word = {}, nil
  local function put(text, groups, width, image)
    if word and word.w > 0 and word.w + width > fit then
      out[#out + 1], word = word, nil
    end
    word = word or { w = 0, gap = 0, space = {}, pieces = {} }
    local last = word.pieces[#word.pieces]
    if last and not image and not last.image and last[2] == groups then
      last[1] = last[1] .. text
    else
      table.insert(word.pieces, { text, groups, image = image })
    end
    word.w = word.w + width
  end
  for _, piece in ipairs(list) do
    if piece.image then
      put(piece[1], piece[2], piece[3], true)
    else
      for _, char in ipairs(vim.fn.split(piece[1], [[\zs]])) do
        if char ~= " " then
          put(char, piece[2], vim.api.nvim_strwidth(char))
        else
          if word then out[#out + 1], word = word, nil end
          local last = out[#out]
          if last then last.gap, last.space = last.gap + 1, piece[2] end
        end
      end
    end
  end
  out[#out + 1] = word
  return out
end

-- Pieces (pieces.lua) of a text in lines of at most that many columns: each its pieces, and
-- its width.
function M.lines(list, columns)
  local out = {}
  for n, line in ipairs(justify.break_lines(words(list, columns), columns, true)) do
    local shown, width = {}, 0
    for k, word in ipairs(line) do
      vim.list_extend(shown, word.pieces)
      width = width + word.w
      if k < #line and word.gap > 0 then
        shown[#shown + 1] = { (" "):rep(word.gap), word.space }
        width = width + word.gap
      end
    end
    out[n] = { shown, width }
  end
  return out
end

-- A line as it shows, in lines of at most that many columns.
-- (without skip bytes at its start, a list item's: blocks.lua)
local function wrap(line, skip, columns, marks, formulas, picture)
  local start = 0
  for _, pattern in ipairs(PREFIXES) do
    local _, last = line:find(pattern)
    if last then
      start = last
      break
    end
  end
  local prefix, hang = pieces.render(line, skip + 1, start, marks, {}, picture)
  local text = pieces.render(line, start + 1, #line, marks, formulas, picture)
  local plain = start == skip
  -- (a column short of the window, where other paragraphs end)
  local fit = math.max(1, columns - hang - 1)
  local out = {}
  local lines = justify.break_lines(words(text, fit), fit, not plain)
  for n, list in ipairs(lines) do
    local shown = n == 1 and vim.tbl_map(pieces.chunk, prefix) or { { (" "):rep(hang) } }
    local extra = plain and justify.stretch(list, fit) or {}
    for k, word in ipairs(list) do
      for _, piece in ipairs(word.pieces) do shown[#shown + 1] = pieces.chunk(piece) end
      if k < #list and word.gap > 0 then
        shown[#shown + 1] = pieces.chunk({ (" "):rep(word.gap + (extra[k] or 0)), word.space })
      end
    end
    out[n] = shown
  end
  return out
end

-- All that how a line shows depends on, but for its math's images.
local function key(line, columns, marks)
  local parts = { columns, line }
  for _, mark in ipairs(marks) do
    local opts = mark.opts
    vim.list_extend(parts, { mark.col, opts.end_col or "", tostring(mark.typed), opts.hl_group or "", opts.virt_text_pos or "" })
    for _, piece in ipairs(opts.virt_text or {}) do vim.list_extend(parts, { piece[1], piece[2] or "" }) end
  end
  return table.concat(parts, "\n")
end

-- Called by render.lua on every render, with what M.find gave; the rest as for
-- tables.lua's.
function M.marks(buf, scan, add, columns, groups, formulas, by_row, editing, near, again)
  local unfinished
  local ends = #groups > 0 and theorems.ends(buf, scan) or {}
  for _, group in ipairs(groups) do
    local typing = editing and editing >= group.first and editing <= group.last
    if typing then unfinished = group end
    local at = { first = group.first, last = group.last, before = group.before, after = group.after, hidden = {},
      lines = {}, ends = {} }
    for row = group.first, group.last do
      local indent, line = scan.indent[row] or 0, scan.lines[row + 1]
      local picture = typing and function() end or pieces.pictures(buf, row, columns - indent, near, again)
      local marks = by_row[row] or {}
      local shown = pieces.remembered(buf, key((scan.skip[row] or 0) .. " " .. line, columns - indent, marks), function()
        local complete = true
        local lines = wrap(line, scan.skip[row] or 0, columns - indent, marks, formulas[row], function(tex)
          local piece = picture(tex)
          complete = complete and piece ~= nil
          return piece
        end)
        return lines, complete
      end)
      if ends[row] then shown = theorems.finish(shown, columns - indent) end
      at.hidden[row], at.ends[row] = true, #line
      at.lines[row] = pieces.in_callouts(blocks.callouts(scan, row), indent, shown)
    end
    hidden.add(at, add)
  end
  return unfinished
end

return M
