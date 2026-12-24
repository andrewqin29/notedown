-- Draws the markdown parts of a note, using Neovim's syntax tree:
--
--   # headings   hides the #s; from ### on, adds a colored bar (# and ## are images)
--   - lists      a bullet for each level, indented; 1. 1. 1. shows as 1. 2. 3.
--   [x] [-]      checkbox icons, at the start of a line or after a bullet
--   > quotes     a bar for each >, also on wrapped lines
--   ---          a line across the window
--   ==text==     highlight
--   --text--     strikethrough
--
-- Skipped inside code, latex, tikz and mermaid blocks. Callouts can't contain headings.
-- In boxed blocks, only what doesn't change the width of the text is drawn: headings
-- get their color, but lists, quotes and lines show as typed.

local M = {}

-- Bullets by level, repeating: dots, then squares. Each is one column wide.
local BULLETS = { "\u{f444}", "\u{f4c3}", "\u{f0a13}", "\u{f0a14}" }
-- How far lists are indented.
local LIST_INDENT = "  "
local UNCHECKED = { "󰄱 ", "NotedownUnchecked" }
local CHECKED = { "󰱒 ", "NotedownChecked" }
local QUOTE = "▋"
local DASH = "─"
-- The color behind a heading, by level.
local HEADING_BARS = { [3] = "NotedownH3Bg", [4] = "NotedownH4Bg", [5] = "NotedownH5Bg", [6] = "NotedownH6Bg" }

local function heading(node, add)
  local marker = node:named_child(0)
  if not marker then return end
  local row, col, _, end_col = marker:range()
  -- The #s and the space after them.
  add(row, col, true, { end_col = end_col + 1, conceal = "" })
  local bar = HEADING_BARS[end_col - col]
  if bar then add(row, 0, true, { line_hl_group = bar }) end
end

-- A heading in a boxed block. Hides its #s and gives the text the heading's color.
local function boxed_heading(buf, node, add)
  local marker = node:named_child(0)
  if not marker then return end
  local row, col, _, end_col = marker:range()
  local line = vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1]
  add(row, col, true, { end_col = end_col + 1, conceal = "" })
  add(row, end_col, false, { end_col = #line, hl_group = "NotedownH" .. (end_col - col), priority = 201 })
end

-- The row where the indent for an item stops (exclusive): at a nested list, or before a
-- blank line that ends the list.
local function indent_end(buf, item, list, inset)
  for child in item:iter_children() do
    -- Ignore lists inside a block in the item.
    if child:type() == "list" and inset[(child:range())] == inset[(item:range())] then return (child:range()) end
  end
  local _, _, end_row = item:range()
  local list_start, _, list_end = list:range()
  local last = list_end - (list_end == list_start and 0 or 1)
  local line = vim.api.nvim_buf_get_lines(buf, last, last + 1, false)[1] or ""
  if list_end == end_row and line == "" then return end_row - 1 end
  return end_row
end

local function bullet(buf, item, marker, at, add)
  local text = vim.treesitter.get_node_text(marker, buf)
  local icon
  if marker:type() == "list_marker_dot" or marker:type() == "list_marker_parenthesis" then
    -- Show the number as typed, or count up if they're all 1.
    local number = tonumber(vim.trim(text):sub(1, -2)) or 0
    icon = (number > 1 and number or at.position) .. "."
  else
    icon = BULLETS[(at.lists - 1) % #BULLETS + 1]
  end
  -- The marker can include the indent before it (tree-sitter-markdown#127).
  local shown = text:match("^%s*") .. icon
  local wider = vim.api.nvim_strwidth(shown) > vim.api.nvim_strwidth(text)
  local row, col, end_row, end_col = marker:range()
  add(row, col, true, {
    end_row = end_row,
    end_col = end_col,
    virt_text = { { shown, "NotedownBullet" } },
    virt_text_pos = wider and "inline" or "overlay",
    hl_mode = "combine", -- keeps a callout's background
    conceal = wider and "" or nil,
  })

  local start = item:range()
  local _, list_col = at.list:range()
  -- Skip blocks inside the item, which blocks.lua indents.
  for r = start, indent_end(buf, item, at.list, at.inset) - 1 do
    if at.inset[r] == at.inset[start] then add(r, list_col, false, { virt_text = { { LIST_INDENT } }, virt_text_pos = "inline", priority = 100 }) end
  end
end

-- Whether there's a checkbox at this byte (from 0): true for [x], false for [-], nil
-- for none. It must be followed by a space or the end of the line.
local function box_at(line, col)
  local mark = line:match("^%[([x%-])%]", col + 1)
  if mark and line:sub(col + 4, col + 4):match("^%s?$") then return mark == "x" end
end

-- Replaces a bullet and checkbox with an icon. The space after it stays, so that the
-- text lines up with other items.
local function checkbox(buf, marker, checked, add)
  local text = vim.treesitter.get_node_text(marker, buf)
  local row, col, end_row, end_col = marker:range()
  add(row, col + #text:match("^%s*"), true, {
    end_row = end_row,
    end_col = end_col + 3,
    conceal = "",
    virt_text = { { LIST_INDENT }, checked and CHECKED or UNCHECKED },
    virt_text_pos = "inline",
  })
end

local function list_item(buf, item, at, add)
  local marker = item:named_child(0)
  if not marker or not marker:type():find("^list_marker") then return end
  local _, _, row, marker_end = marker:range()
  local checked = box_at(vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or "", marker_end)
  if checked ~= nil then
    checkbox(buf, marker, checked, add)
  else
    bullet(buf, item, marker, at, add)
  end
end

-- Checkboxes without a bullet, at the start of a line. Not in boxed blocks.
local function bare_checkboxes(scan, add)
  for i, line in ipairs(scan.lines) do
    local row = i - 1
    local indent = #line:match("^%s*")
    local checked = box_at(line, indent)
    if checked ~= nil and not scan.fenced[row] and not scan.verbatim[row] and not scan.box[row] then
      add(row, indent, true, {
        end_col = math.min(indent + 4, #line),
        conceal = "",
        virt_text = { checked and CHECKED or UNCHECKED },
        virt_text_pos = "inline",
      })
    end
  end
end

-- Draws a bar over each >. A marker node has one >, but the start of a continuation
-- line has one for each quote it's in.
local function quote(buf, node, at, add)
  local row, col = node:range()
  local text = vim.treesitter.get_node_text(node, buf)
  local n = 0
  for byte in text:gmatch("()>") do
    n = n + 1
    if n > at.quotes then break end
    add(row, col + byte - 1, true, {
      end_col = col + byte,
      virt_text = { { QUOTE, "NotedownQuote" } },
      virt_text_pos = "overlay",
      hl_mode = "combine",
      virt_text_repeat_linebreak = true,
    })
  end
end

-- The row and column of a byte offset in a node's text.
local function locate(start_row, start_col, text, offset)
  local before = text:sub(1, offset)
  local _, newlines = before:gsub("\n", "")
  if newlines == 0 then return start_row, start_col + offset end
  return start_row + newlines, #before:match("[^\n]*$")
end

-- Finds each --text--, as { from, to } in bytes from 1 (end exclusive). There can't be
-- a space just inside the marks, or a letter or digit just outside. So "a--b", "a -- b"
-- and "--help" don't count. Only within one line.
function M.strikes(text)
  local list = {}
  local start = 1
  while true do
    local from = text:find("%-%-[^%s%-]", start)
    if not from then break end
    start = from + 2
    if not text:sub(from - 1, from - 1):match("[%w%-]") then
      local close = text:find("--", from + 2, true)
      if close and not text:sub(from, close):find("\n")
          and not text:sub(close - 1, close - 1):match("%s")
          and not text:sub(close + 2, close + 2):match("[%w%-]") then
        list[#list + 1] = { from, close + 2 }
        start = close + 2
      end
    end
  end
  return list
end

-- Finds each __text__, in the same form, by markdown's rules for _. Markdown's parser
-- finds most of these itself (see queries.lua), but misses ones that end in a digit,
-- like "__1, 3 or 9__".
function M.underlines(text)
  local list = {}
  local start = 1
  while true do
    local from = text:find("__[^%s_]", start)
    if not from then break end
    start = from + 2
    if not text:sub(from - 1, from - 1):match("[%w_]") then
      local close = text:find("__", from + 2, true)
      if close and not text:sub(from, close):find("\n")
          and not text:sub(close - 1, close - 1):match("[%s_]")
          and not text:sub(close + 2, close + 2):match("[%w_]") then
        list[#list + 1] = { from, close + 2 }
        start = close + 2
      end
    end
  end
  return list
end

-- Finds each ==text==, in the same form. There can't be a space just inside the marks,
-- so "if a == b and c == d" doesn't count, and neither does "a==b and c==d".
function M.highlights(text)
  local list = {}
  local start = 1
  while true do
    local from = text:find("==[^%s=]", start)
    if not from then break end
    start = from + 2
    if text:sub(from - 1, from - 1) ~= "=" then
      local close = text:find("=", from + 2, true)
      if close and text:sub(close, close + 1) == "==" and text:sub(close + 2, close + 2) ~= "="
          and not text:sub(close - 1, close - 1):match("%s")
          and not (text:sub(from - 1, from - 1):match("%w") and text:sub(close + 2, close + 2):match("%w")) then
        list[#list + 1] = { from, close + 2 }
        start = close + 2
      end
    end
  end
  return list
end

-- Finds each *text* or _text_, depending on `mark`, in the same form. For text that
-- isn't part of the note itself, where markdown's parser can't be used.
function M.emphasis(text, mark)
  local list = {}
  local start, char = 1, vim.pesc(mark)
  while true do
    local from = text:find(char .. "[^%s" .. char .. "]", start)
    if not from then break end
    start = from + 1
    if not text:sub(from - 1, from - 1):match("[%w\\" .. char .. "]") then
      local close = from + 1
      repeat
        close = text:find(char, close + 1)
      until not close or not text:sub(close - 1, close - 1):match("[%s" .. char .. "]")
        and not text:sub(close + 1, close + 1):match("[%w" .. char .. "]")
      if close then
        list[#list + 1] = { from, close + 1 }
        start = close + 1
      end
    end
  end
  return list
end

-- Draws ==highlights==, --strikethrough-- and any __underlines__ the parser missed, in
-- the text of a paragraph, heading or table cell. Not inside `code` or links.
local function inline_marks(buf, scan, node, add)
  local text = vim.treesitter.get_node_text(node, buf)
  local start_row, start_col, last_row = node:range()
  -- Markdown reads a centered table as a paragraph. Blank out the -- in its second
  -- line.
  local _, in_table = require("notedown.tables").find(scan)
  for row = start_row, last_row do
    local found = in_table[row]
    if found and found.center and row == found.first + 1 then
      local lines = vim.split(text, "\n", { plain = true })
      local at = row - start_row + 1
      if lines[at] then lines[at] = (" "):rep(#lines[at]) end
      text = table.concat(lines, "\n")
    end
  end
  local function plain(row, col)
    local at = node:named_descendant_for_range(row, col, row, col)
    return at and at:type() == "inline"
  end
  -- `in_callout` is a different highlight to use inside callouts.
  local function mark(from, to, group, in_callout)
    local row, col = locate(start_row, start_col, text, from - 1)
    local end_row, end_col = locate(start_row, start_col, text, to - 1)
    if not scan.verbatim[row] and not scan.verbatim[end_row] and plain(row, col) and plain(end_row, end_col) then
      add(row, col, true, { end_col = col + 2, conceal = "" })
      add(end_row, end_col - 2, true, { end_col = end_col, conceal = "" })
      if in_callout and scan.note[row] then group = in_callout end
      add(row, col, false, { end_row = end_row, end_col = end_col, hl_group = group })
    end
  end
  for _, high in ipairs(M.highlights(text)) do mark(high[1], high[2], "NotedownHighlight", "NotedownCalloutHighlight") end
  for _, strike in ipairs(M.strikes(text)) do mark(strike[1], strike[2], "NotedownStrikethrough") end
  for _, under in ipairs(M.underlines(text)) do mark(under[1], under[2], "@markup.underline.notedown_inline") end
end

-- `code` in callouts. A callout's background covers the background of its text, so draw
-- the code again on top. In pieces, one for each place where Neovim can wrap it.
local function code_in_callouts(buf, scan, node, add)
  if node:type() ~= "code_span" then
    for child in node:iter_children() do code_in_callouts(buf, scan, child, add) end
    return
  end
  local first, last = node:named_child(0), node:named_child(node:named_child_count() - 1)
  if not first or first:equal(last) then return end
  local _, _, start_row, start_col = first:range()
  local end_row, end_col = last:range()
  for row = start_row, end_row do
    local kind, line = scan.note[row], scan.lines[row + 1]
    local from = row == start_row and start_col or 0
    local text = line:sub(from + 1, row == end_row and end_col or #line)
    for at, piece in text:gmatch(kind and "()([^%s!@*%-+;:,./?]*[%s!@*%-+;:,./?]*)" or "^$") do
      if piece ~= "" and not piece:find("\t") then
        add(row, from + at - 1, "insert", { virt_text = { { piece, kind.shade } }, virt_text_pos = "overlay" })
      end
    end
  end
end

-- Blocks that don't contain anything else to draw. Except in quotes, where they can
-- contain > marks.
local LEAVES = { paragraph = true, atx_heading = true, setext_heading = true, thematic_break = true,
  fenced_code_block = true, indented_code_block = true, html_block = true, pipe_table = true,
  link_reference_definition = true }

-- Draws a block and everything in it. `at` says where it is: lists and quotes (how many
-- it's in), list (the outermost one) and position (its place in the list). We pass this
-- down because looking up a node's parents is slow. Blocks with syntax errors show as
-- typed.
local function block_marks(buf, scan, node, at, add)
  local type, row = node:type(), node:range()
  if type == "list" then
    -- A list inside a block in a list item starts at level 1 again.
    local inner = scan.inset[row] ~= (at.list and scan.inset[(at.list:range())])
    at = { lists = inner and 1 or at.lists + 1, quotes = at.quotes, list = not inner and at.list or node, inset = scan.inset }
  elseif type == "block_quote" then
    at = { lists = at.lists, quotes = at.quotes + 1, list = at.list, inset = scan.inset }
  elseif type == "atx_heading" then
    if node:has_error() then
      -- Shows as typed.
    elseif scan.box[row] then
      boxed_heading(buf, node, add)
    elseif not scan.block[row] then
      heading(node, add)
    end
  elseif not scan.verbatim[row] and not scan.box[row] then
    if type == "list_item" then
      if not node:has_error() then list_item(buf, node, at, add) end
    elseif type == "block_quote_marker" or type == "block_continuation" then
      if at.quotes > 0 then quote(buf, node, at, add) end
    elseif type == "thematic_break" then
      add(row, 0, true, { virt_text = { { DASH:rep(vim.o.columns), "NotedownDash" } }, virt_text_pos = "overlay",
        hl_mode = "combine" })
    end
  end
  if LEAVES[type] and at.quotes == 0 then return end

  local position = 0
  for child in node:iter_children() do
    if type == "list" then
      position = child:type() == "list_item" and position + 1 or 0
      at.position = position
    end
    block_marks(buf, scan, child, at, add)
  end
end

-- The note's <!-- comments --> outside code: { row, from, to } for each line, in bytes
-- as in M.strikes.
function M.comments(scan)
  local list, open = {}, false
  for i, line in ipairs(scan.lines) do
    local row, start = i - 1, 1
    if scan.fenced[row] or scan.verbatim[row] then
      open = false
    else
      local code = {}
      for from, to in line:gmatch("()`+.-`+()") do code[#code + 1] = { from, to } end
      while true do
        local from = open and start or line:find("<!--", start, true)
        for _, span in ipairs(not open and from and code or {}) do
          if from > span[1] and from < span[2] then from = nil break end
        end
        if not from then break end
        local _, last = line:find("-->", open and start or from + 4, true)
        list[#list + 1] = { row, from, (last or #line) + 1 }
        open = not last
        if open then break end
        start = last + 1
      end
    end
  end
  -- A comment that is never closed doesn't count.
  if open then
    while #list > 0 do
      local last = table.remove(list)
      if scan.lines[last[1] + 1]:find("<!--", last[2], true) == last[2] then break end
    end
  end
  return list
end

-- Adds the marks for render.lua.
function M.marks(buf, scan, add)
  for _, comment in ipairs(M.comments(scan)) do
    if comment[3] > comment[2] then
      add(comment[1], comment[2] - 1, false, { end_col = comment[3] - 1, hl_group = "NotedownDash", priority = 200 })
    end
  end
  buf = require("notedown.blocks").flat(buf)
  local ok, parser = pcall(vim.treesitter.get_parser, buf, "notedown")
  if not ok or not parser then return end
  parser:parse(true)
  bare_checkboxes(scan, add)
  for _, tree in pairs(parser:trees()) do
    block_marks(buf, scan, tree:root(), { lists = 0, quotes = 0, inset = scan.inset }, add)
  end
  for _, node in ipairs(require("notedown.inline").with(buf, scan, { "==", "--", "__" })) do
    -- inline_marks checks each row itself, since a paragraph can start on a block's <<
    -- line.
    if not node:has_error() then inline_marks(buf, scan, node, add) end
  end
  if next(scan.note) then
    for _, node in ipairs(require("notedown.inline").with(buf, scan, { "`" })) do code_in_callouts(buf, scan, node, add) end
  end
end

return M
