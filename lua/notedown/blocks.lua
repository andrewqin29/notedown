-- Finds and draws >> blocks. A block starts with >> and a tag, and ends with << on a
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
--   theorem, lemma, corollary, proposition, definition, example, proof
--             see theorems.lua
--   latex     formulas, one per line. With a label after the tag, they get a number (theorems.lua)
--   tikz      a drawing. \begin{tikzpicture} is optional.
--   mermaid   a diagram
--   image     the path or URL of a picture. After the tag there can be its width, as a
--             percentage of the text's, left, right or center, and a caption in quotes.
--   video     the path of a video. After the tag there can be the same, and auto, loop
--             and mute.
--   title, subtitle
--             large centered text. A subtitle can be inside a title. "boxed" after the tag
--             puts a box around it.
--   boxed     text in a box drawn with line characters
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

local memo = require("notedown.memo")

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

-- Whether a block of one kind can contain another. Callouts can contain any, and titles
-- can contain subtitles.
function M.holds(kind, inner)
  return kind.bg ~= nil or (kind.banner and inner.banner and inner.banner < kind.banner) or false
end

-- Names for languages, in addition to Neovim's filetypes and file extensions such as
-- "js". Includes some languages that Neovim may not be able to highlight.
local LANGUAGES = {
  ["c++"] = "cpp", ["c#"] = "cs", csharp = "cs", ["f#"] = "fsharp",
  asm = "asm", assembly = "asm",
  bash = "sh", shell = "sh", console = "sh",
  docker = "dockerfile", makefile = "make",
  golang = "go",
  ml = "ocaml",
  ["objective-c"] = "objc",
  pl = "perl",
  powershell = "ps1",
  octave = "matlab",
  agda = "agda", coq = "coq", rocq = "coq", elixir = "elixir", ex = "elixir", lean = "lean", llvm = "llvm",
  nim = "nim", wgsl = "wgsl",
  text = "text", txt = "text", plain = "text",
}

-- The tree-sitter parser for a filetype, if it's installed and has highlights. Without
-- one, we use the syntax file that Neovim has for most languages.
local function parser_for(filetype)
  local lang = vim.treesitter.language.get_lang(filetype) or filetype
  local ok, added = pcall(vim.treesitter.language.add, lang)
  if not ok or not added then return nil end
  local found, query = pcall(vim.treesitter.query.get, lang, "highlights")
  return found and query and lang or nil
end

local function has_syntax(filetype)
  return filetype:find("^[%w_-]+$") ~= nil and #vim.api.nvim_get_runtime_file("syntax/" .. filetype .. ".vim", false) > 0
end

-- The kind of a code block, from its tag: { code = filetype, parser = its name or nil,
-- name = tag }, or false if it isn't a language.
local function code_kind(tag)
  for _, filetype in ipairs({ LANGUAGES[tag] or tag, vim.filetype.match({ filename = "file." .. tag }) }) do
    local parser = parser_for(filetype)
    if parser or LANGUAGES[tag] or has_syntax(filetype) then
      return { code = filetype, parser = parser, name = tag }
    end
  end
  return false
end

local code_kinds = {} -- by tag

local function kind_for(tag)
  if M.kinds[tag] then return M.kinds[tag] end
  if code_kinds[tag] == nil then code_kinds[tag] = code_kind(tag) end
  return code_kinds[tag] or nil
end

local BAR = "▋"
M.BAR = BAR

-- The width of a callout's bar and the space after it. Nested callouts have one each.
M.BAR_WIDTH = 2
-- How far lists are indented (markdown.lua).
M.LIST_SHIFT = 2
-- The spaces that autoindent.lua adds before what's in a block. A callout's bar takes the
-- same space, so there the bar goes over them.
M.STEP = M.BAR_WIDTH

-- For 'formatlistpat', which decides how far wrapped lines are indented: as many
-- columns as it matches at the start of the line ('breakindentopt' is list:-1, see
-- render.lua). Each pattern matches as many columns as the rendered line has before its
-- text. Other lines, such as paragraphs, aren't indented.
--
--   "- [x] x"  5: the list's indent (2), the checkbox and a space
--   "[x] x"    2: the checkbox and a space
--   "- x"      4: the list's indent, the bullet and a space
--   "1. x"     5: the list's indent, "1." and a space
--   "> x"      2 for each >: the bar and a space
M.list_pattern = table.concat({
  [=[^\s*[-*+]\s\+\[[x-]\]]=],
  [=[^\s*\%(\[[x-]\]\%(\s\|$\)\)\@=..]=],
  [=[^\s*[-*+]\s\+\S.]=],
  [=[^\s*\d\+[.)]\s\+\S.]=],
  [=[^\%(>\s\?\)\+]=],
}, [[\|]])

local MARGIN = 20
local list_start = vim.regex(M.list_pattern)

-- Sets 'formatlistpat'. Lines in callouts and outputs have a bar that isn't part of the
-- text, so no general pattern can match them. For each of those lines, we add a pattern
-- that matches the start of exactly that line, and is longer by the width of the bars. Only
-- for those that may wrap, since Neovim tries every pattern on every line that it draws.
--
-- Lines with the same spaces in front and the same width share a pattern, which is faster.
local function set_list_pattern(buf, scan)
  local columns = require("notedown.window").columns(buf) or 0
  local out, groups, done = {}, {}, {}
  local function add(row, width)
    local raw = scan.raw[row + 1]
    -- MARGIN is for what drawing adds: bullets, checkboxes, and math wider than its text.
    if done[row] or not raw:find("%S") or #raw + width + MARGIN <= columns then return end
    done[row] = true
    local space, text = raw:match("^( *)(.*)$")
    local key = #space .. " " .. width
    if not groups[key] then
      groups[key] = { space = space, width = width }
      out[#out + 1] = groups[key]
    end
    table.insert(groups[key], vim.fn.escape(vim.fn.strcharpart(text, 0, 40), [[\]]))
  end
  for _, block in ipairs(scan.blocks) do -- inner ones first
    for row = block.first + 1, block.last - 1 do
      if block.kind.output then
        add(row, block.at + M.BAR_WIDTH)
      elseif scan.note[row] then
        local _, width = list_start:match_str(scan.lines[row + 1])
        add(row, scan.indent[row] + (width and math.max(0, width - (scan.skip[row] or 0)) or 0))
      end
    end
  end
  -- Leave the spaces that autoindent.lua added out of the others.
  for row = 0, #scan.lines - 1 do
    if scan.pad[row] > 0 and not done[row] then
      local _, width = list_start:match_str(scan.lines[row + 1])
      add(row, width or #scan.lines[row + 1]:match("^ *"))
    end
  end
  local patterns = vim.tbl_map(function(group)
    return [[^\%(]] .. group.space .. [[\%(\V]] .. table.concat(group, [[\|]]) .. [[\m\)\)\@=]] .. ("."):rep(group.width)
  end, out)
  patterns[#patterns + 1] = M.list_pattern
  local pattern = table.concat(patterns, [[\|]])
  if vim.bo[buf].formatlistpat ~= pattern then vim.bo[buf].formatlistpat = pattern end
end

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
--   box       rows inside boxed blocks. They're markdown, but we don't draw anything that
--             would change their width.
--   fenced    rows of ``` and ~~~ fences, including their first and last line
local scans = {}

-- If the line starts a block: its kind, its title, and the spaces before it.
local function block_start(line)
  local space, tag, title = line:match("^( *)>>%s*([%w%+#_-]+)%s*(.-)%s*$")
  if not tag then return nil end
  if title ~= "" then
    local tags = vim.split((tag .. " " .. title):lower(), "%s+")
    table.sort(tags)
    local both = TOGETHER[table.concat(tags, " ")]
    if both then return both, "", #space end
  end
  local kind = kind_for(tag:lower())
  if kind then return kind, title, #space end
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
    local kind, title, indent = block_start(line)
    if not kind or open and not M.holds(open.kind, kind) then return nil end
    local list, shift = items[#stack], 0
    if indent ~= (open and open.indent or 0) then
      local i = #list
      while i > 0 and list[i].content > indent do i = i - 1 end
      if i == 0 then return nil end
      shift = list[i].shift
    end
    local from = open and open.kind.bg and open.at + M.BAR_WIDTH - open.indent or open and open.at - open.indent or 0
    return { kind = kind, title = title, indent = indent, at = from + indent + shift, shift = shift, parents = {} }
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

local function has_pad(scan)
  if scan.padded == nil then
    scan.padded = false
    for _, pad in pairs(scan.pad) do
      if pad > 0 then scan.padded = true break end
    end
  end
  return scan.padded
end

-- Markdown takes a line that's indented by 4 as code. So where autoindent.lua added spaces,
-- the syntax tree for drawing is that of a hidden buffer with scan.lines, whose columns are
-- those of the marks. Returns that buffer, or the note's own if there are none.
local flats = {}

function M.flat(buf)
  local scan = M.scan(buf)
  if not has_pad(scan) then return buf end
  if not (flats[buf] and vim.api.nvim_buf_is_valid(flats[buf])) then
    flats[buf] = vim.api.nvim_create_buf(false, true)
    vim.bo[flats[buf]].undolevels = -1
    -- It isn't shown, so only the text of paragraphs needs trees of its own, and not what's in them.
    vim.treesitter.get_parser(flats[buf], "notedown", { error = false, injections = {
      notedown = '([(inline) (pipe_table_cell)] @injection.content (#set! injection.language "notedown_inline"))',
      notedown_inline = "",
    } })
  end
  M.update(flats[buf], scan.lines)
  return flats[buf]
end

-- And the tree that Neovim highlights the note with leaves those spaces out. Called before
-- it's parsed.
local PARTS = 30 -- the least in a tree, except the last
local parts = {} -- by buffer, the change that it was last set for

function M.set_parts(buf)
  local scan = M.scan(buf)
  if parts[buf] == scan.tick or not parts[buf] and not has_pad(scan) then return end
  local parser = vim.treesitter.get_parser(buf, "notedown", { error = false })
  if not parser then return end
  if not has_pad(scan) then
    parts[buf] = nil
    parser:set_included_regions({})
    return
  end
  parts[buf] = scan.tick
  -- Neovim goes through all of a tree's parts for each line it draws. So make a new tree now
  -- and then, at a tag or heading after a blank line, where markdown starts over.
  local trees, list, from, offset = {}, {}, { 0, 0, 0 }, 0
  local comment = false
  local function cut(row, resume)
    if offset > from[3] then list[#list + 1] = { from[1], from[2], from[3], row, 0, offset } end
    from = { row, resume, offset + resume }
  end
  for i, line in ipairs(scan.raw) do
    local row, pad = i - 1, scan.pad[i - 1]
    local fresh = #list >= PARTS and not comment and scan.raw[i - 1] == "" and line:find("^[>#][># ]")
      and not scan.fenced[row] and not (scan.block[row] and scan.block[row - 1])
    if pad > 0 or fresh then cut(row, pad) end
    if fresh then trees[#trees + 1], list = list, {} end
    -- The plain find first, since the pattern is slow on a line without one.
    local opens = line:find("<!--", 1, true) and line:match(".*()<!%-%-")
    if opens or comment then comment = not line:find("-->", opens or 1, true) end
    offset = offset + #line + 1
  end
  cut(#scan.raw, 0)
  trees[#trees + 1] = list
  local before = parser:included_regions()
  local new = #before ~= #trees
  parser:set_included_regions(trees)
  -- Neovim only parses the trees on the screen, and at the next change it forgets the others.
  -- Then they'd all be new here, and be made again. Parsing any line makes the whole tree.
  for i, tree in ipairs(trees) do
    if (new or not before[i]) and tree[1] then parser:parse({ tree[1][1], tree[1][1] + 1 }) end
  end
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
  callback = function(ev)
    local flat = flats[ev.buf]
    scans[ev.buf], parts[ev.buf], flats[ev.buf] = nil, nil, nil
    if flat then
      vim.schedule(function()
        if vim.api.nvim_buf_is_valid(flat) then vim.api.nvim_buf_delete(flat, { force = true }) end
      end)
    end
  end,
})

-- Highlights code with a tree-sitter parser. Returns the group for each byte, by row
-- (from 1) and byte (from 0). Later captures are more specific, so they win.
local function parsed(lang, text, code)
  local groups = {}
  for row = 1, #code do groups[row] = {} end
  local query = vim.treesitter.query.get(lang, "highlights")
  local tree = vim.treesitter.get_string_parser(text, lang):parse()[1]
  for id, node in query:iter_captures(tree:root(), text) do
    local name = query.captures[id]
    if not name:find("^_") and name ~= "spell" and name ~= "nospell" and name ~= "conceal" then
      local group = "@" .. name .. "." .. lang
      local start_row, start_col, end_row, end_col = node:range()
      for row = start_row, math.min(end_row, #code - 1) do
        local from = row == start_row and start_col or 0
        local to = row == end_row and end_col or #code[row + 1]
        for col = from, to - 1 do groups[row + 1][col] = group end
      end
    end
  end
  return groups
end

-- Highlights code with a syntax file, in a hidden buffer for each filetype.
local syntax_buffers = {}

local function by_syntax(filetype, code)
  local buf = syntax_buffers[filetype]
  local new = not buf or not vim.api.nvim_buf_is_valid(buf)
  if new then
    buf = vim.api.nvim_create_buf(false, true)
    vim.bo[buf].synmaxcol = 0
    syntax_buffers[filetype] = buf
  end
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, code)
  local groups = {}
  vim.api.nvim_buf_call(buf, function()
    if new then
      vim.cmd("silent! runtime! syntax/" .. filetype .. ".vim")
      vim.cmd("silent! syntax sync fromstart")
    end
    local names = {}
    for row, line in ipairs(code) do
      groups[row] = {}
      for col = 1, #line do
        local id = vim.fn.synID(row, col, 1)
        if id ~= 0 then
          names[id] = names[id] or vim.fn.synIDattr(vim.fn.synIDtrans(id), "name")
          groups[row][col - 1] = names[id]
        end
      end
    end
  end)
  return groups
end

-- Highlights code and caches the result: a list of { row, from, to, group }, from 0.
-- The key is the parser (or ""), the filetype and the code, separated by newlines.
local highlighted = memo(function(key)
  local lang, filetype, text = key:match("^(.-)\n(.-)\n(.*)$")
  local code = vim.split(text, "\n", { plain = true })
  if lang == "" and not has_syntax(filetype) then return {} end
  local ok, groups
  if lang ~= "" then
    ok, groups = pcall(parsed, lang, text, code)
  else
    ok, groups = pcall(by_syntax, filetype, code)
  end
  if not ok then return {} end

  local out = {}
  for row, line in ipairs(code) do
    local start = 0
    for col = 1, #line do
      if col == #line or groups[row][col] ~= groups[row][start] then
        local group = groups[row][start]
        if group then out[#out + 1] = { row - 1, start, col, group } end
        start = col
      end
    end
  end
  return out
end)

-- The highlights for the lines of a code block, in the same form.
function M.highlights(kind, code)
  return highlighted((kind.parser or "") .. "\n" .. kind.code .. "\n" .. table.concat(code, "\n"))
end

-- The lines inside a block, without the indent of its list item.
function M.inside(scan, block)
  local lines = vim.list_slice(scan.lines, block.first + 2, block.last)
  if block.indent == 0 then return lines end
  return vim.tbl_map(function(line) return line:sub(math.min(block.indent, #line:match("^ *")) + 1) end, lines)
end

-- Adds the marks for render.lua. pictures(row, color) returns the function that draws
-- the math on a row (pieces.lua).
function M.marks(buf, scan, add, pictures)
  local lines = scan.lines
  -- A bar goes over spaces that autoindent.lua added, if there are any left on the row, and
  -- else before the text. Either way it's drawn at its column too, on every screen row.
  local left = {}
  local function covers(row)
    left[row] = left[row] or scan.pad[row]
    if left[row] < M.BAR_WIDTH then return false end
    left[row] = left[row] - M.BAR_WIDTH
    return true
  end
  local devicons -- false if it isn't installed
  set_list_pattern(buf, scan)
  require("notedown.theorems").list(buf, scan)

  for _, block in ipairs(scan.blocks) do
    local kind, start = block.kind, block.indent

    if block.shift > 0 then
      -- Indent it like the text of its list item. Callouts do this below, since their
      -- background starts at the bar.
      for row = block.first, block.last do
        if not kind.bg or row == block.first or row == block.last then
          add(row, math.min(start, #lines[row + 1]:match("^ *")), false,
            { virt_text = { { (" "):rep(block.shift) } }, virt_text_pos = "inline", priority = 50 })
        end
      end
    end
    if kind.bg and start > 0 and #block.parents == 0 then
      for row = block.first, block.last - 1 do
        add(row, 0, false, { virt_text = { { (" "):rep(block.at), "Normal" } }, virt_text_win_col = 0, virt_text_repeat_linebreak = true })
      end
    end

    if kind.output then
      -- Replace the >> line with "output" or the way it failed, and draw a thin line on
      -- the left. When folded, it starts with a ▸ instead.
      local bar = { "│ ", "NotedownOutputBar" }
      local label = { { "output", "NotedownOutputLabel" } }
      if block.title ~= "" then
        label = { { "✗ ", "NotedownError" }, { "output · " .. block.title, "NotedownError" } }
      elseif block.last == block.first + 1 then
        label = { { "output · nothing printed", "NotedownOutputLabel" } }
      end
      -- Empty output can't be folded.
      local hint = block.last > block.first + 1 and { { " · enter to fold", "NotedownOutputLabel" } } or {}
      for _, folded in ipairs({ false, true }) do
        add(block.first, start, true, {
          end_col = #lines[block.first + 1],
          conceal = "",
          virt_text = vim.list_extend(vim.list_extend({ folded and { "▸ ", "NotedownOutputBar" } or bar }, label), folded and {} or hint),
          virt_text_pos = "inline",
        }, nil, function(closed_at)
          local closed = closed_at(block.first)
          return (closed ~= nil and closed.first == block.first) == folded
        end)
      end
      for row = block.first + 1, block.last - 1 do
        local line = lines[row + 1]
        local from = math.min(start, #line:match("^ *"))
        local before = (" "):rep(start - from) .. (covers(row) and "" or bar[1])
        if before ~= "" then
          add(row, from, false, { virt_text = { { before, bar[2] } }, virt_text_pos = "inline", right_gravity = false })
        end
        if #line > 0 then
          add(row, 0, false, { end_col = #line, hl_group = "NotedownOutput", priority = 200 })
          add(row, 0, false, { virt_text = { bar }, virt_text_win_col = block.at,
            virt_text_repeat_linebreak = true, hl_mode = "combine" })
        end
      end
      add(block.last, 0, true, { end_col = #lines[block.last + 1], conceal_lines = "" })
    elseif kind.code then
      -- Replace the >> line with the language's icon and name, highlight the code, and
      -- hide the << line. The code itself isn't changed.
      -- Only look for the plugin once, since that's slow if it isn't installed.
      if devicons == nil then
        local ok, found = pcall(require, "nvim-web-devicons")
        devicons = ok and found
      end
      local icon, icon_hl
      if devicons then icon, icon_hl = devicons.get_icon_by_filetype(kind.code) end
      add(block.first, start, true, {
        virt_text = { { (icon or " ") .. " ", icon_hl or "NotedownCodeLabel" } },
        virt_text_pos = "overlay",
        hl_mode = "combine",
      })
      add(block.first, start + 2, true, {
        end_col = #lines[block.first + 1],
        conceal = "",
        virt_text = { { kind.name, "NotedownCodeLabel" } },
        virt_text_pos = "inline",
      })
      local run = require("notedown.run")
      if run.knows(kind.code) then
        add(block.first, #lines[block.first + 1], true, {
          virt_text = { { " · shift+enter to run", "NotedownOutputLabel" } },
          virt_text_pos = "inline",
        }, nil, function() return run.ready(buf, block.first) end)
      end
      local code = M.inside(scan, block)
      for _, hl in ipairs(M.highlights(kind, code)) do
        local cut = #lines[block.first + 2 + hl[1]] - #code[hl[1] + 1]
        add(block.first + 1 + hl[1], cut + hl[2], false, { end_col = cut + hl[3], hl_group = hl[4] })
      end
      add(block.last, 0, true, { end_col = #lines[block.last + 1], conceal_lines = "" })
    elseif kind.box then
      -- Draw the top of the box over the >> line, the bottom over the <<, and a border
      -- on both sides of each line. Its width is measured from the text as typed, so
      -- that it still fits when the cursor is on a line and its hidden characters show.
      local width = vim.api.nvim_strwidth(lines[block.first + 1]) - start - 4
      for row = block.first + 1, block.last - 1 do
        width = math.max(width, vim.api.nvim_strwidth((lines[row + 1]:gsub("^ *", function(all) return all:sub(start + 1) end))))
      end
      local border = "NotedownBoxBorder"
      add(block.first, start, true, {
        virt_text = { { "┌" .. ("─"):rep(width + 2) .. "┐", border } },
        virt_text_pos = "overlay",
        hl_mode = "combine",
      })
      for row = block.first + 1, block.last - 1 do
        local line = lines[row + 1]
        if covers(row) then
          add(row, 0, false, { virt_text = { { "│ ", border } }, virt_text_win_col = block.at, hl_mode = "combine" })
        else
          add(row, math.min(start, #line:match("^ *")), false, {
            virt_text = { { "│ ", border } },
            virt_text_pos = "inline",
            right_gravity = false,
          })
        end
        if #line > 0 then
          add(row, 0, false, { end_col = #line, hl_group = "NotedownBoxText", priority = 200 })
        end
        add(row, 0, false, { virt_text = { { "│", border } }, virt_text_win_col = block.at + width + 3 })
      end
      add(block.last, start, true, {
        virt_text = { { "└" .. ("─"):rep(width + 2) .. "┘", border } },
        virt_text_pos = "overlay",
        hl_mode = "combine",
      })
    elseif kind.banner then
      -- The image of the title covers the block (images/). Without images, color its
      -- text, except for the >> and << lines of subtitles.
      local markers = {}
      for _, inner in ipairs(block.inner or {}) do markers[inner.first], markers[inner.last] = true, true end
      for row = block.first + 1, block.last - 1 do
        if not markers[row] then add(row, 0, false, { end_col = #lines[row + 1], hl_group = "NotedownTitle" }) end
      end
    elseif kind.chart or kind.math or kind.video or kind.picture then
      -- An image covers the block (images/). Without images, its text shows.
      if block.number then
        add(block.first, 0, false, {
          virt_text = { { "(" .. block.number .. ") ", "NotedownNumber" } },
          virt_text_pos = "right_align",
        }, nil, function() return not require("notedown.images").shown_at(buf, block.first) end)
      end
    else
      local title = { { (kind.icon or "") .. " " .. (kind.title or ""), kind.fg } }
      local first = lines[block.first + 1]
      local at = not kind.theorem and block.title ~= "" and #first:gsub("%s+$", "") - #block.title + 1
      if at then
        local pieces = require("notedown.pieces")
        local shown = pieces.render(first, at, #first, {}, pieces.math(first), pictures(block.first, kind.fg), kind.fg)
        title = pieces.on_tint(kind, vim.list_extend({ { kind.icon .. " ", kind.fg } }, vim.tbl_map(pieces.chunk, shown)))
      elseif kind.theorem then
        title = { { " " .. block.tag .. " ", "NotedownTheoremTag" }, { " ", hl }, { block.rest, "NotedownTheoremTitle" } }
      end
      -- Give every line from the title to the last one the callout's background. A
      -- nested callout draws its background over the outer one's, and its bar after the
      -- outer bar.
      local hl = kind.fg
      local depth = #block.parents
      for row = block.first, block.followed and block.last or block.last - 1 do
        add(row, 0, false, { line_hl_group = kind.bg, priority = 100 + depth })
      end

      -- The title line: cover the >> with a bar and hide the rest, then add the icon
      -- and title. In a list item, the bar is added together with the title.
      if start == 0 then
        add(block.first, 0, true, {
          virt_text = { { BAR .. " ", hl } },
          virt_text_pos = "overlay",
        })
      else
        table.insert(title, 1, { BAR .. " ", hl })
        -- Also draw it at its column, since a title's image hides the text before it.
        add(block.first, 0, true, { virt_text = { { BAR .. " ", hl } }, virt_text_win_col = block.at })
      end
      -- Hide a theorem's title while its image shows. Otherwise Neovim would count it
      -- when wrapping, and the number could show twice. A folded title is always text.
      local as_text = kind.theorem and function(closed_at)
        return closed_at(block.first) ~= nil or not require("notedown.images").shown_at(buf, block.first)
      end or nil
      add(block.first, start == 0 and 2 or start, true, {
        end_col = #lines[block.first + 1],
        conceal = "",
        virt_text = title,
        virt_text_pos = "inline",
      }, nil, as_text)
      if block.number then
        add(block.first, 0, true, {
          virt_text = { { "(" .. block.number .. ") ", hl } },
          virt_text_pos = "right_align",
        }, nil, as_text)
      end

      -- The lines inside: add a bar before the text, and draw a second one over it that
      -- repeats on wrapped lines (set_list_pattern indents those). The first bar goes
      -- before a list's indent, so that lists are indented inside the block.
      local around = block.parents[depth]
      for row = block.first + 1, block.last - 1 do
        -- Start after the spaces that belong to the list item.
        local spaces = #lines[row + 1]:match("^ *")
        local from = math.min(start, spaces)
        local pad = block.shift + start - from - (around and around.indent - math.min(around.indent, spaces) or 0)
        local before = { pad > 0 and { (" "):rep(pad) } or nil }
        if not covers(row) then before[#before + 1] = { BAR .. " ", hl } end
        if #before > 0 then
          add(row, from, false, { virt_text = before, virt_text_pos = "inline", right_gravity = false, priority = depth })
        end
        add(row, 0, false, {
          -- Include the space, because Neovim doesn't draw the background below a
          -- wrapped line's indent.
          virt_text = { { BAR .. " ", hl } },
          virt_text_win_col = block.at,
          virt_text_repeat_linebreak = true,
        })
        if kind.text and #lines[row + 1] > 0 then
          -- Below any other color of the text, but above a quote's, since markdown's
          -- parser sees these lines as a quote.
          add(row, 0, false, { end_col = #lines[row + 1], hl_group = kind.text, priority = 95 })
        end
      end

      -- Text sits low in its row, so a background that ends right below it looks cut
      -- off. Add a thin strip to the row after the <<, if that's blank. It's hidden
      -- together with the << line's marks.
      local below = lines[block.last + 2]
      if below and not below:find("%S") then
        add(block.last + 1, 0, { block.last, block.last }, {
          virt_text = { { ("▔"):rep(vim.o.columns), kind.edge } },
          virt_text_win_col = block.at,
          hl_mode = "combine",
          priority = 1, -- below the line above the footnotes
        })
      end

      -- Hide the << line. If the next block is joined to this one and folded, show it
      -- as the space between them, since we can't draw that over a folded line.
      local function next_folded(closed_at)
        local closed = block.followed and closed_at(block.last + 1)
        return closed and closed.first == block.last + 1
      end
      add(block.last, 0, true, { end_col = #lines[block.last + 1], conceal_lines = "" }, nil,
        block.followed and function(closed_at) return not next_folded(closed_at) end or nil)
      if block.followed then
        add(block.last, 0, true, { virt_text = { { BAR .. " ", hl } }, virt_text_pos = "overlay" }, nil, next_folded)
      end
    end
  end
  -- Hide the added spaces that no bar goes over, as in code.
  for row, pad in pairs(scan.pad) do
    local rest = left[row] or pad
    if rest > 0 then
      scan.concealed[row] = rest
      add(row, -pad, false, { end_col = rest - pad, conceal = "" })
    end
  end
end

return M
