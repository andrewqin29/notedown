-- Finds >> blocks, which block_marks.lua draws. A block starts with >> and a tag, and ends with << on a
-- line of its own:
--
--   >> note Remember
--   The *identity* is unique.
--   <<
--
-- The tags, in upper or lower case:
--
--   note, tip, important, warning, caution
--             a callout: a colored title, and a bar and background for every line. Text after
--             the tag replaces the title.
--   theorem, lemma, corollary, proposition, definition, example, problem, proof
--             see theorems.lua
--   latex     formulas, one per line. With a label after the tag, they get a number (theorems.lua)
--   tikz      a drawing. \begin{tikzpicture} is optional.
--   mermaid   a diagram
--   image     the path or URL of a picture. After the tag there can be its width, as a
--             percentage of the text's, left, right or center, and a caption in quotes.
--   video     the path of a video. After the tag there can be the same, and auto, loop
--             and mute.
--   title, subtitle
--             large centered text. A subtitle can be inside a title.
--   boxed     text in a box drawn with line characters. Before or after the tag of a
--             title, subtitle, latex, tikz, mermaid, image or video, it puts that in a box.
--   python, rust, ...
--             highlighted code in any language. Shift-Enter runs it (run.lua).
--   output    what the code above it printed
--
-- latex, tikz, mermaid, image, video and title blocks are shown as images (images/). In
-- terminals that can't show images, their text shows as typed.
--
-- Callouts and theorems can contain other blocks, including callouts. Each << ends the
-- innermost open one. In all other blocks, except titles, >> has no meaning, so code
-- can contain it. A block in a list item is indented like the item's text:
--
--   - The orbits tile S:
--     >> latex
--     |S| = |S^G| + \sum |\text{orbit}|
--     <<
--
-- What's in a block can be indented by two more spaces, blocks in it too (autoindent.lua).
-- That's only to make the text easier to read, and changes nothing about how it's drawn.
--
-- A block without a << isn't drawn, and neither is one inside a ``` fence. The >> and
-- << lines show as typed while the cursor is on them. Other markdown viewers, such as
-- GitHub, show them as plain text.

local M = {}

local function theorem(word, size, rest)
  return vim.tbl_extend("error", { theorem = word, size = size, fg = "NotedownTheorem", bg = "NotedownTheoremBg",
    edge = "NotedownTheoremEdge", shade = "NotedownTheoremCode", text = "NotedownTheoremText" }, rest)
end

-- The kinds of blocks. Callouts have an icon, a title, and highlight groups
-- (highlights.lua): fg (bar and title), bg (background), edge (the strip below the
-- block) and shade (`code`). Theorems have a word instead of the icon and title, a text
-- color, and the size of their title relative to the text.
M.kinds = {
  note      = { icon = "󰋽", title = "Note",      fg = "NotedownNote",      bg = "NotedownNoteBg", edge = "NotedownNoteEdge", shade = "NotedownNoteCode" },
  tip       = { icon = "󰌶", title = "Tip",       fg = "NotedownTip",       bg = "NotedownTipBg", edge = "NotedownTipEdge", shade = "NotedownTipCode" },
  important = { icon = "󰅾", title = "Important", fg = "NotedownImportant", bg = "NotedownImportantBg", edge = "NotedownImportantEdge", shade = "NotedownImportantCode" },
  warning   = { icon = "󰀪", title = "Warning",   fg = "NotedownWarning",   bg = "NotedownWarningBg", edge = "NotedownWarningEdge", shade = "NotedownWarningCode" },
  caution   = { icon = "󰳦", title = "Caution",   fg = "NotedownCaution",   bg = "NotedownCautionBg", edge = "NotedownCautionEdge", shade = "NotedownCautionCode" },
  theorem     = theorem("Theorem", 1.25, { numbered = true }),
  lemma       = theorem("Lemma", 1, { numbered = true }),
  corollary   = theorem("Corollary", 1, { numbered = true }),
  proposition = theorem("Proposition", 1, { numbered = true }),
  definition  = theorem("Definition", 1, { numbered = true }),
  example     = theorem("Example", 1, { folds = true }),
  problem     = theorem("Problem", 1, { named = true, folds = true }),
  proof       = theorem("Proof", 1, { proof = true, folds = true }),
  latex     = { math = true },
  tikz      = { chart = "tikz" },
  mermaid   = { chart = "mermaid" },
  video     = { video = true },
  image     = { picture = true },
  boxed     = { box = true },
  output    = { code = "text", name = "output", output = true, folds = true },
  title     = { banner = 1 }, -- its size, relative to the setting title_size
  subtitle  = { banner = 2 / 3 },
}

-- Tags that can be combined, in any order. The keys have them in alphabetical order.
local TOGETHER = {
  ["boxed title"] = { banner = M.kinds.title.banner, boxed = true },
  ["boxed subtitle"] = { banner = M.kinds.subtitle.banner, boxed = true },
}

-- Whether a block shows as an image that can have a box: >> latex boxed. A title's box is
-- part of its image instead.
local function boxable(kind) return kind ~= nil and (kind.math or kind.chart or kind.picture or kind.video) ~= nil end

-- Whether a block of one kind can contain another. Callouts can contain any, and titles
-- can contain subtitles.
function M.holds(kind, inner)
  return kind.bg ~= nil or (kind.banner and inner.banner and inner.banner < kind.banner) or false
end

local code_kinds = {} -- by tag

local function kind_for(tag)
  if M.kinds[tag] then return M.kinds[tag] end
  if code_kinds[tag] == nil then code_kinds[tag] = require("notedown.code").kind(tag) end
  return code_kinds[tag] or nil
end

-- A callout's bar.
M.BAR = "▋"

-- Its width with the space after it. Nested callouts have one each.
M.BAR_WIDTH = 2
-- How far lists are indented (markdown.lua).
M.LIST_SHIFT = 2
-- The spaces that autoindent.lua adds before what's in a block. A callout's bar takes the
-- same space, so there the bar goes over them.
M.STEP = M.BAR_WIDTH

-- What M.scan returns, by buffer. It's read from the note's lines once per change. Rows
-- are from 0:
--
--   raw       the buffer's lines
--   lines     the same without the spaces that autoindent.lua added. Everything that draws
--             the note uses these, so its columns count from here too. They're turned into
--             the buffer's columns when marks are placed (M.place).
--   pad       for each row, how many spaces that is
--   was       the tags whose blocks are indented, or were before they lost their <<
--   added     rows added in edits that aren't indented like the rest of their block
--   flat      the tags whose blocks were read as not indented because a << is missing
--   missing   how many << are missing
--   concealed how many of them have to be hidden, for rows where no bar goes over them all.
--             Set when the note is drawn.
--   blocks    a list of { first, last, kind, title, ... }, with inner blocks first:
--               parents  the callouts around it, outermost first
--               inner    the subtitles in a title; for those, `within` is the title
--               boxed    whether its image has a box around it. A title's is in its kind.
--               indent   the spaces before its >>, if it's in a list item
--               shift    how far that list item is indented by markdown.lua
--               at       the column where it's drawn
--               pad      the spaces added before what's in it, 0 or M.STEP
--               left     those, and the ones added before the block itself
--   open      the blocks that have no <<, outermost first
--   block     the innermost complete block on each row, including >> and <<
--   verbatim  rows that aren't markdown: >> and << lines, and the contents of code, latex,
--             tikz, mermaid, image, video and title blocks
--   code      rows of the contents of those, except for titles
--   note      rows inside callouts, with the kind of the innermost one
--   indent    rows inside callouts, with the columns before their text
--   skip      rows inside callouts in a list, with how many of their leading spaces belong
--             to the list item
--   inset     rows of blocks in a list item, with the innermost block
--   box       rows inside boxed blocks. They're markdown, but can't contain tables or
--             lines (---), and their paragraphs aren't justified.
--   fenced    rows of ``` and ~~~ fences, including their first and last line
local scans = {}

-- If the line starts a block: its kind, its title, the spaces before it, and whether its image has
-- a box around it.
local function block_start(line)
  local space, tag, title = line:match("^( *)>>%s*([%w%+#_-]+)%s*(.-)%s*$")
  if not tag then return nil end
  local boxed = false
  if title ~= "" then
    local tags = vim.split((tag .. " " .. title):lower(), "%s+")
    table.sort(tags)
    local both = TOGETHER[table.concat(tags, " ")]
    if both then return both, "", #space end
    local inner, rest = title:match("^(%S+)%s*(.*)$")
    if tag:lower() == "boxed" and boxable(M.kinds[inner:lower()]) then tag, title, boxed = inner, rest, true end
  end
  local kind = kind_for(tag:lower())
  if kind and boxable(kind) then
    -- It can be between the other words, but not in a caption.
    local words, caption = title:match('^([^"]*)(.*)$')
    words = vim.tbl_filter(function(word)
      if word:lower() ~= "boxed" then return true end
      boxed = true
    end, vim.split(words, "%s+", { trimempty = true }))
    title = vim.trim(table.concat(words, " ") .. " " .. caption)
  end
  if kind then return kind, title, #space, boxed end
end

function M.starts(line) return block_start(line) ~= nil end

-- Updates `items` for a line: the list items it's in, outermost first, including one it
-- starts. Each is { content, shift }: the column where its text starts, and how far
-- markdown.lua indents its other lines.
local function in_items(items, line, after_blank)
  local item = line:find("^%s*[-*+%d%[]") and require("notedown.lists").parse(line)
  local indent = #line:match("^ *")
  if item or after_blank or line:find("^#") then
    while #items > 0 and items[#items].content > indent do items[#items] = nil end
  end
  if item then items[#items + 1] = { content = item.content, shift = item.box and 0 or M.LIST_SHIFT } end
end

-- Whether what's in the block that starts on line `i` is indented by autoindent.lua.
-- Callouts go by their first line, since they can have others in lists. In code every line
-- has to be. `code` is the block that this is the output of, if any: outputs are indented if
-- their code is, since a program can print spaces itself.
local function indented(raw, i, kind, code)
  if code and code.pad == 0 then return false end
  local tag = #raw[i]:match("^ *")
  local any, spaces = false, false
  for j = i + 1, #raw do
    local line = raw[j]
    local space = #line:match("^ *")
    if not line:find("%S") then
      spaces = spaces or space >= tag + M.STEP
    elseif space <= tag and line:find("^ *<<%s*$") then
      break
    elseif space < tag + M.STEP then
      return false
    elseif kind.bg or kind.banner then
      return true
    else
      any = true
    end
  end
  return any or spaces
end

-- Whether a block that was indented before an edit still is. Lines that were added don't
-- count if they aren't, or one would change how all the others are read.
local function still_indented(raw, i, added)
  local tag, count = #raw[i]:match("^ *"), 0
  for j = i + 1, #raw do
    local space = #raw[j]:match("^ *")
    if raw[j]:find("%S") then
      if space >= tag + M.STEP then
        count = count + 1
      elseif not added[j - 1] then
        if space <= tag and raw[j]:find("^ *<<%s*$") then break end
        count = count - 1
      end
    end
  end
  return count > 0
end

-- `was` and `added` are from `carry`. `flat` has the rows of tags whose blocks don't count as
-- indented because they have no <<.
local function read(raw, was, added, flat)
  was, added, flat = was or {}, added or {}, flat or {}
  local lines = {}
  local code -- the last code block, if only blank lines came after it
  local scan = { raw = raw, lines = lines, was = was, added = added, pad = {}, concealed = {}, blocks = {}, block = {}, verbatim = {}, code = {}, note = {}, indent = {},
    skip = {}, inset = {}, box = {}, fenced = {} }
  local stack, fence = {}, nil -- the open blocks, innermost last
  -- The list items around the line, by how many blocks are open, and whether the
  -- previous line is blank.
  local items, blank = { [0] = {} }, true
  -- The block that a line starts, if it's allowed in the open one. Returns nil if it's
  -- indented but not in line with a list item's text.
  local function start(line, open)
    local kind, title, indent, boxed = block_start(line)
    if not kind or open and not M.holds(open.kind, kind) then return nil end
    local list, shift = items[#stack], 0
    if indent ~= (open and open.indent or 0) then
      local i = #list
      while i > 0 and list[i].content > indent do i = i - 1 end
      if i == 0 then return nil end
      shift = list[i].shift
    end
    local from = open and open.kind.bg and open.at + M.BAR_WIDTH - open.indent or open and open.at - open.indent or 0
    return { kind = kind, title = title, boxed = boxed, indent = indent, at = from + indent + shift, shift = shift, parents = {} }
  end
  local function enter(block, i)
    local inside = was[i - 1] and still_indented(raw, i, added) or indented(raw, i, block.kind, block.kind.output and code)
    block.pad = inside and not flat[i - 1] and M.STEP or 0
    block.left = scan.pad[i - 1] + block.pad
  end
  -- Whether the line is the open block's <<. It can be as far in as what's in the block,
  -- except in code, where that's more code.
  local function closes(i, open)
    local space = raw[i]:match("^( *)<<%s*$")
    local most = open.left - open.pad + open.indent + ((open.kind.bg or open.kind.banner) and open.pad or 0)
    return space ~= nil and #space <= most
  end
  for i, line in ipairs(raw) do
    local row = i - 1
    local open = stack[#stack]
    local closing = open and closes(i, open)
    local pad = open and math.min(#line:match("^ *"), closing and open.left - open.pad or open.left) or 0
    line = line:sub(pad + 1)
    lines[i], scan.pad[row] = line, pad
    if pad > 0 and pad == open.left then added[row] = nil end
    local marker, rest = line:match("^%s*(```+)(.*)$")
    if not marker then marker, rest = line:match("^%s*(~~~+)(.*)$") end
    -- ```x``` is inline code, and a line that ends a fence has nothing after the marks.
    if marker and (fence and rest:find("%S") or not fence and marker:find("`") and rest:find("`", 1, true)) then marker = nil end
    if marker and not open then
      scan.fenced[row] = true
      if not fence then
        fence = marker
      elseif marker:sub(1, 1) == fence:sub(1, 1) and #marker >= #fence then
        fence = nil
      end
    elseif open then
      if closing then
        open.last = row
        scan.blocks[#scan.blocks + 1] = open
        code = open.kind.code and not open.kind.output and open or nil
        stack[#stack] = nil
      elseif open.kind.bg or open.kind.banner then
        local block = start(line, open)
        if block then
          local parents = vim.list_slice(open.parents)
          block.first, block.parents = row, parents
          if open.kind.bg then
            parents[#parents + 1] = open
          else
            block.within = open
            open.inner = open.inner or {}
            table.insert(open.inner, block)
          end
          stack[#stack + 1] = block
          items[#stack] = {}
          enter(block, i)
        elseif line:find("%S") then
          in_items(items[#stack], line, blank)
        end
      end
    elseif fence then
      scan.fenced[row] = true
    else
      local block = start(line)
      if block then
        block.first = row
        stack[1], items[1] = block, {}
        enter(block, i)
      elseif line:find("%S") then
        in_items(items[0], line, blank)
      end
    end
    blank = not line:find("%S")
    if not blank and not closing then code = nil end
  end
  -- What's in a block without a << shows as typed.
  local again = false
  for _, block in ipairs(stack) do
    if block.pad > 0 then flat[block.first], again = true, true end
  end
  if again then
    local scan_flat = read(raw, was, added, flat)
    scan_flat.missing = #stack
    return scan_flat
  end
  scan.flat, scan.missing = flat, #stack
  -- One without a << for now, as while a block is typed in it, is remembered too.
  for _, block in ipairs(scan.blocks) do was[block.first] = block.pad > 0 or nil end
  for row in pairs(flat) do was[row] = true end
  scan.open = stack
  -- Outer blocks first, so that inner ones replace them.
  for i = #scan.blocks, 1, -1 do
    local block = scan.blocks[i]
    local markdown = block.kind.bg ~= nil or block.kind.box
    for row = block.first, block.last do
      scan.block[row] = block
      if block.indent > 0 then scan.inset[row] = block end
      local inside = row > block.first and row < block.last
      if not (markdown and inside) then
        scan.verbatim[row] = true
        scan.code[row] = inside and not block.kind.banner or nil
      elseif block.kind.box then
        scan.box[row] = true
      else
        scan.note[row] = block.kind
        scan.indent[row] = block.at + M.BAR_WIDTH
        scan.skip[row] = block.indent > 0 and math.min(block.indent, #lines[row + 1]:match("^ *")) or nil
      end
    end
  end
  return scan
end

-- The number of lines that are the same at the start and at the end of two lists.
local function common(old, new)
  local first, last = 0, 0
  local most = math.min(#old, #new)
  while first < most and old[first + 1] == new[first + 1] do first = first + 1 end
  while last < most - first and old[#old - last] == new[#new - last] do last = last + 1 end
  return first, last
end

-- What to remember from the scan before an edit: the tags whose blocks were indented, and the
-- lines that were added since, as they may not be. Both by row in `raw`.
local function carry(before, raw)
  local was, added = {}, {}
  local first, last = common(before.raw, raw)
  local by = #raw - #before.raw
  -- Lines that only lost spaces weren't added.
  local spaces = {}
  for row = first, #before.raw - last - 1 do
    local space, text = before.raw[row + 1]:match("^( *)(.*)$")
    if not before.added[row] then spaces[text] = math.max(spaces[text] or 0, #space) end
  end
  for row = 0, #raw - 1 do
    local edited = row >= first and row < #raw - last
    local old = row < first and row or (not edited or by == 0) and row - by or nil
    if edited then
      local space, text = raw[row + 1]:match("^( *)(.*)$")
      added[row] = (spaces[text] or 0) <= #space or nil
    else
      added[row] = before.added[old]
    end
    was[row] = old and before.was[old] and raw[row + 1]:find("^ *>>") and true or nil
  end
  return was, added
end

function M.scan(buf)
  if buf == 0 then buf = vim.api.nvim_get_current_buf() end
  local tick = vim.api.nvim_buf_get_changedtick(buf)
  if scans[buf] and scans[buf].tick == tick then return scans[buf] end
  local raw = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local scan = read(raw, scans[buf] and carry(scans[buf], raw))
  scan.tick = tick
  scans[buf] = scan
  return scan
end

-- Whether the row is a >> line without a << of its own: it has none, or it took the one
-- of another block.
function M.unclosed(buf, row)
  local scan = M.scan(buf)
  for _, block in ipairs(scan.open) do
    if block.first == row then return true end
  end
  local lines = vim.list_slice(scan.raw)
  table.remove(lines, row + 1)
  local without = read(lines)
  if without.missing < scan.missing then return true end
  for _, block in ipairs(scan.blocks) do
    if block.first == row then
      for _, other in ipairs(without.blocks) do
        if other.last == block.last - 1 then return true end
      end
    end
  end
  return false
end

-- Whether a block starting on this row, with any tag, would have a <<, and the callouts
-- around it still would too.
function M.closed(buf, at)
  local scan = M.scan(buf)
  local stack = {} -- the open blocks; `ours` marks this one and those around it
  for i, line in ipairs(scan.lines) do
    local row = i - 1
    local open = stack[#stack]
    if row == at then
      for _, block in ipairs(stack) do block.ours = true end
      stack[#stack + 1] = { kind = { bg = "any" }, ours = true }
    elseif open and line:match("^ *<<%s*$") then
      stack[#stack] = nil
    elseif not scan.fenced[row] then
      local kind = block_start(line)
      if kind and (not open or M.holds(open.kind, kind)) then stack[#stack + 1] = { kind = kind } end
    end
  end
  for _, block in ipairs(stack) do
    if block.ours then return false end
  end
  return true
end

-- Replaces the lines of a buffer that differ.
function M.update(buf, lines)
  local old = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local first, last = common(old, lines)
  if first == #old and first == #lines then return end
  vim.api.nvim_buf_set_lines(buf, first, #old - last, false, vim.list_slice(lines, first + 1, #lines - last))
end

-- Turns a mark's columns from those of scan.lines into the buffer's.
function M.place(scan, row, col, opts)
  local pad = scan.pad[row] or 0
  if opts.end_col then opts.end_col = opts.end_col + (scan.pad[opts.end_row or row] or 0) end
  return col + pad, opts
end

-- For the highlight queries (queries.lua): whether the row is code in a >> block.
-- Always false in buffers that aren't rendered.
function M.is_code(buf, row)
  return scans[buf] ~= nil and M.scan(buf).code[row] == true
end

-- The callouts around the row, outermost first.
function M.callouts(scan, row)
  local block, list = scan.block[row], {}
  if not block then return list end
  for _, parent in ipairs(block.parents) do
    if parent.last then list[#list + 1] = parent end
  end
  if block.kind.bg and row > block.first and row < block.last then list[#list + 1] = block end
  return list
end

vim.api.nvim_create_autocmd("BufUnload", {
  group = vim.api.nvim_create_augroup("notedown.blocks", { clear = true }),
  callback = function(ev) scans[ev.buf] = nil end,
})

-- The lines inside a block, without the indent of its list item.
function M.inside(scan, block)
  local lines = vim.list_slice(scan.lines, block.first + 2, block.last)
  if block.indent == 0 then return lines end
  return vim.tbl_map(function(line) return line:sub(math.min(block.indent, #line:match("^ *")) + 1) end, lines)
end

return M
