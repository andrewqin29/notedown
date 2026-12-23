-- notedown's >> blocks. Callouts, without a > on every line:
--
--   >> note            (or tip, important, warning, caution)
--   hello
--   this is a note
--   <<
--
-- renders like GitHub's "> [!NOTE]" callout: a colored title line, then a bar
-- in front of every line of the block, wrapped lines included. Text after the
-- tag replaces the title (">> tip Keyboard shortcuts"). Tags are written in
-- lowercase; capitals work the same (">> NOTE").
--
--   >> latex
--   x^2 = y^3
--   \sum_{i=1}^{n} i \leq \frac{n^2}{2}
--   <<
--
-- shows the formulas typeset, one per line and centered, as an image made with
-- pdflatex (images/). The LaTeX shows while the cursor is in the block. A block
-- that already starts with \begin (aligned, cases, ...) is typeset as it is.
--
-- Where images can't be shown (a terminal without kitty's graphics protocol),
-- the block shows as typed, as mermaid and tikz blocks do.
--
--   >> mermaid
--   graph LR
--     source --> compiler --> program
--   <<
--
-- shows the diagram as an image made by mermaid-cli (mmdc), sized and centered
-- like other images, in the color of math (assets/mermaid/config.json).
--
--   >> tikz
--   \node[draw, circle] (a) {$S_3$};
--   \node[draw, circle, below=of a] (b) {$A_3$};
--   \draw[->] (a) -- (b);
--   <<
--
-- shows the drawing, white (black on a light background) where it sets no color, made with pdflatex like the
-- formulas. A block with its own \begin{tikzpicture} or \begin{tikzcd} is drawn
-- as it is.
--
--   >> video auto loop
--   clips/orbit.mp4
--   <<
--
-- shows the video, looked for like a picture. <Space> on it plays and pauses.
-- With auto it plays by itself, with loop again when it ends, and with mute
-- without its sound.
--
--   >> python         (or any language: rust, js, haskell, ...)
--   x = 1
--   <<
--
-- shows the code highlighted, with the language's icon and name over it. Shift-Enter
-- runs it (run.lua), and what it prints goes under it:
--
--   >> output
--   1
--   <<
--
-- shows its lines in gray after a thin line. After the tag is how it failed, if it did.
--
--   >> boxed
--   Chapter 1: A Tour of Computer Systems
--   <<
--
-- shows its lines in white inside a box drawn with line characters, as wide as
-- the longest line, with a column of room either side.
--
--   >> theorem Lagrange
--   The order of a subgroup divides the group's.
--   <<
--
-- and lemma, corollary, proposition, definition, example and proof: theorems.lua.
--
--   >> title
--   Abstract Algebra
--   <<
--
-- shows its lines as the note's title, larger than a # heading and centered, in a
-- color of its own: an image, like a heading. ">> title boxed", or ">> boxed title",
-- puts it in a box. ">> subtitle" is the same, smaller, on its own or in a title:
--
--   >> title
--   Abstract Algebra
--   >> subtitle
--   Fall 2026
--   <<
--   <<
--
-- Callouts, and theorems, can hold other blocks, callouts too: each << closes the innermost
-- block still open, and a block inside a callout is drawn with the callout's
-- bar and tint in front of it.
--
--   >> note
--   The orbits tile S:
--   >> latex
--   |S| = |S^G| + \sum |\text{orbit}|
--   <<
--   <<
--
-- A block in a list item is indented as the item's text is, its << too:
--
--   - The orbits tile S:
--     >> latex
--     |S| = |S^G| + \sum |\text{orbit}|
--     <<
--
-- Other blocks hold only their own lines: a ">> x" line in code is code.
--
-- A block shows only once its << is there, and not inside fenced code blocks.
-- The marker lines of a callout show as typed while the cursor is on them. This
-- isn't markdown, so other markdown viewers (GitHub included) show the >> and
-- << lines as they are.

local memo = require("notedown.memo")

local M = {}

local function theorem(word, size, rest)
  return vim.tbl_extend("error", { theorem = word, size = size, fg = "NotedownTheorem", bg = "NotedownTheoremBg",
    edge = "NotedownTheoremEdge", shade = "NotedownTheoremCode", text = "NotedownTheoremText" }, rest)
end

-- Each kind of block. Callouts have an icon and title, and are drawn in
-- their color on a tint of it (highlights.lua has the colors, and defines
-- fg, bg, edge, the tint as a text color, and shade, for `code` in it). Theorem
-- blocks have a word that starts their title in place of those, are in white, or
-- black on a light background, and have the title's size, of the text's.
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
  boxed     = { box = true },
  output    = { code = "text", name = "output", output = true, folds = true },
  title     = { banner = 2.25 }, -- its size, of the text's
  subtitle  = { banner = 1.5 },
}

-- Tags that go together, in any order: by their names in alphabetical order.
local TOGETHER = {
  ["boxed title"] = { banner = M.kinds.title.banner, boxed = true },
  ["boxed subtitle"] = { banner = M.kinds.subtitle.banner, boxed = true },
}

-- Whether a block of a kind can have one of the other in it: callouts any, and a
-- title a smaller one.
function M.holds(kind, inner)
  return kind.bg ~= nil or (kind.banner and inner.banner and inner.banner < kind.banner) or false
end

-- Code blocks: ">> python" ... "<<" shows the code highlighted, like a ```python
-- block. The tag is a language's name in nvim (its filetype), or the ending of
-- its files (">> js"), or one of these: other names for them, and languages nvim
-- may have no colors for, shown without.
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

-- What highlights a filetype: its tree-sitter parser, if it's installed with
-- highlights, or else the syntax file nvim comes with for most languages.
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

-- The kind of code block a tag is: { code = filetype, parser = its parser's
-- name or nil, name = the tag }, or false if it's no language.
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

-- How a line in a callout starts while rendered: a bar and a space for each
-- callout around it.
M.BAR_WIDTH = 2
-- How far in lists are moved (markdown.lua).
M.LIST_SHIFT = 2

-- How far in a wrapped line continues while notedown renders, with
-- 'breakindentopt' list:-1 (render.lua): as many columns as
-- 'formatlistpat' matches at the start of the line. Each match below is as long
-- as the rendered prefix in front of the text, so wrapped lines continue under
-- the text. Lines that match nothing, like paragraphs, continue at the left.
--
--   "- [x] x"  5: two columns of list indent, then the checkbox and a space
--   "[x] x"    2: the checkbox and a space (the [x] matched only ahead)
--   "- x"      4: the indent, then "● " (hence the 2 extra characters matched)
--   "1. x"     5: the indent, then "1. "
--   "> x"      2: the bar and a space, for each level of quote
M.list_pattern = table.concat({
  [=[^\s*[-*+]\s\+\[[x-]\]]=],
  [=[^\s*\%(\[[x-]\]\%(\s\|$\)\)\@=..]=],
  [=[^\s*[-*+]\s\+\S.]=],
  [=[^\s*\d\+[.)]\s\+\S.]=],
  [=[^\%(>\s\?\)\+]=],
}, [[\|]])

-- Lines in a >> block have a bar in front that isn't in the text, so no pattern
-- can know to indent them. Instead, each render adds one alternative per line
-- in a block, matching that line's own start, longer than usual by the bars.
local function set_list_pattern(buf, scan)
  local extra = {}
  for _, block in ipairs(scan.blocks) do
    for row = block.first + 1, block.last - 1 do
      local line = scan.lines[row + 1]
      if block.kind.output and line:find("%S") then
        local start = vim.fn.escape(vim.fn.strcharpart(line, 0, 40), [[\]])
        extra[#extra + 1] = [[^\%(\V]] .. start .. [[\m\)\@=]] .. ("."):rep(block.at + M.BAR_WIDTH)
      elseif scan.note[row] and line:find("%S") then
        local match = vim.fn.matchstrpos(line, M.list_pattern)
        local width = scan.indent[row] + (match[2] >= 0 and math.max(0, match[3] - match[2] - (scan.skip[row] or 0)) or 0)
        local start = vim.fn.escape(vim.fn.strcharpart(line, 0, 40), [[\]])
        extra[#extra + 1] = [[^\%(\V]] .. start .. [[\m\)\@=]] .. ("."):rep(width)
      end
    end
  end
  extra[#extra + 1] = M.list_pattern
  local pattern = table.concat(extra, [[\|]])
  if vim.bo[buf].formatlistpat ~= pattern then vim.bo[buf].formatlistpat = pattern end
end

-- The note's >> blocks and ``` fences, read from its lines once per change:
--
--   lines     the buffer's lines
--   blocks    each block as { first, last, kind, title, parents }, rows
--             from 0, inner blocks before the ones around them; parents are
--             the callouts around it, outermost first. A title has inner, the
--             subtitles in it, and they have within, the title. indent is the
--             spaces before its >>, in a list item; at, the column it's drawn from
--   open      the blocks with no <<, outermost first
--   block     rows of a block, its >> and << lines included
--   verbatim  rows that aren't markdown: a block's >> and << lines, and the
--             lines of code, latex, tikz, mermaid and video blocks
--   code      rows of a code block's lines
--   note      rows inside a callout, to the innermost one's kind
--   indent    rows inside a callout, to the columns before their text: bars, and in
--             a list what the item's text is moved in by
--   skip      rows inside a callout in a list, to the spaces at their start that
--             are the item's
--   inset     rows of a block in a list item, to the innermost
--   box       rows inside a boxed block: markdown text, but nothing that
--             would change how wide it is (lists, quotes, justifying)
--   fenced    rows of ``` and ~~~ fences, delimiters included
--
-- A block shows only once its << is there, and not inside a fence. Inside a
-- callout a ">> x" line starts a block in it, and inside a title a ">> subtitle"
-- one; inside any other block only its << counts, so code can contain ">> x" and ``` lines.
local scans = {}

-- The kind and title of a block the line starts, if it does, and the spaces before it.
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

-- The list items the line is in or starts, outermost first, from those the one before
-- it was in: each { content, shift }, the column its text starts at and how many columns
-- markdown.lua moves its other lines in by.
local function in_items(items, line, after_blank)
  local item = line:find("^%s*[-*+%d%[]") and require("notedown.lists").parse(line)
  local indent = #line:match("^ *")
  if item or after_blank or line:find("^#") then
    while #items > 0 and items[#items].content > indent do items[#items] = nil end
  end
  if item then items[#items + 1] = { content = item.content, shift = item.box and 0 or M.LIST_SHIFT } end
end

local function read(lines)
  local scan = { lines = lines, blocks = {}, block = {}, verbatim = {}, code = {}, note = {}, indent = {},
    skip = {}, inset = {}, box = {}, fenced = {} }
  local stack, fence = {}, nil -- the blocks open, innermost last
  -- The list items the line is in, by the block it's in (0 for none), and whether the one
  -- before it is blank.
  local items, blank = { [0] = {} }, true
  -- The block a line starts in the open one, or outside any: nil if it's indented, but not as
  -- an item's text is.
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
  for i, line in ipairs(lines) do
    local row = i - 1
    local open = stack[#stack]
    local marker, rest = line:match("^%s*(```+)(.*)$")
    if not marker then marker, rest = line:match("^%s*(~~~+)(.*)$") end
    -- (```x``` is code in a line of text, and nothing comes after one that ends a fence)
    if marker and (fence and rest:find("%S") or not fence and marker:find("`") and rest:find("`", 1, true)) then marker = nil end
    if marker and not open then
      scan.fenced[row] = true
      if not fence then
        fence = marker
      elseif marker:sub(1, 1) == fence:sub(1, 1) and #marker >= #fence then
        fence = nil
      end
    elseif open then
      local space = line:match("^( *)<<%s*$")
      if space and #space <= open.indent then
        open.last = row
        scan.blocks[#scan.blocks + 1] = open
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
      elseif line:find("%S") then
        in_items(items[0], line, blank)
      end
    end
    blank = not line:find("%S")
  end
  scan.open = stack
  -- Outer blocks first, so a row's innermost callout is the one kept.
  local outer_first = vim.list_slice(scan.blocks)
  table.sort(outer_first, function(a, b) return #a.parents < #b.parents end)
  for _, block in ipairs(outer_first) do
    local markdown = block.kind.bg ~= nil or block.kind.box
    for row = block.first, block.last do
      scan.block[row] = true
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

function M.scan(buf)
  if buf == 0 then buf = vim.api.nvim_get_current_buf() end
  local tick = vim.api.nvim_buf_get_changedtick(buf)
  if scans[buf] and scans[buf].tick == tick then return scans[buf] end
  local scan = read(vim.api.nvim_buf_get_lines(buf, 0, -1, false))
  scan.tick = tick
  scans[buf] = scan
  return scan
end

-- Whether the row is a block's >> line and there's no << for it: none after it, or only
-- one that is another block's if this line isn't there.
function M.unclosed(buf, row)
  local scan = M.scan(buf)
  for _, block in ipairs(scan.open) do
    if block.first == row then return true end
  end
  for _, block in ipairs(scan.blocks) do
    if block.first == row then
      local lines = vim.list_slice(scan.lines)
      table.remove(lines, row + 1)
      for _, other in ipairs(read(lines).blocks) do
        if other.last == block.last - 1 then return true end
      end
    end
  end
  return false
end

-- Whether a block starting on the row, whatever its tag, would have its << (and
-- so would the callouts around it).
function M.closed(buf, at)
  local scan = M.scan(buf)
  local stack = {} -- of the blocks open: their kinds, and if it's this one or around it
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

-- Whether the row is code in a >> block, for the highlight queries
-- (queries.lua): in a buffer that isn't rendered (never scanned), none is.
function M.is_code(buf, row)
  return scans[buf] ~= nil and M.scan(buf).code[row] == true
end

-- The callouts the row is inside, outermost first.
function M.callouts(scan, row)
  local list = {}
  for _, block in ipairs(scan.blocks) do
    if block.kind.bg and row > block.first and row < block.last then list[#list + 1] = block end
  end
  table.sort(list, function(a, b) return #a.parents < #b.parents end)
  return list
end

vim.api.nvim_create_autocmd("BufWipeout", {
  group = vim.api.nvim_create_augroup("notedown.blocks", { clear = true }),
  callback = function(ev) scans[ev.buf] = nil end,
})

-- The highlight group at each byte of the code (its lines): by row from 1, then
-- byte from 0. By a parser, later (more specific) captures winning.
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

-- By a syntax file, in a buffer of its own for each filetype.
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

-- The highlights of code: { row, from, to, group } each, rows and bytes from 0.
-- key is the parser (or nothing), the filetype and the code, on lines of their own.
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

-- The highlights of a code block's lines: { row, from, to, group } each, from 0.
function M.highlights(kind, code)
  return highlighted((kind.parser or "") .. "\n" .. kind.code .. "\n" .. table.concat(code, "\n"))
end

-- A block's lines, without the spaces before them that are its list item's.
function M.inside(scan, block)
  local lines = vim.list_slice(scan.lines, block.first + 2, block.last)
  if block.indent == 0 then return lines end
  return vim.tbl_map(function(line) return line:sub(math.min(block.indent, #line:match("^ *")) + 1) end, lines)
end

-- Called by render.lua on every render. pictures(row, color) gives what shows math on the
-- row (pieces.lua).
function M.marks(buf, scan, add, pictures)
  local lines = scan.lines
  set_list_pattern(buf, scan)
  require("notedown.theorems").list(buf, scan)

  for _, block in ipairs(scan.blocks) do
    local kind, start = block.kind, block.indent

    if block.shift > 0 then
      -- As far in as its list item's text (markdown.lua leaves its lines). A callout's bars
      -- are after that, and nothing has its tint before it.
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
      -- "output" and how it failed in place of the >> line, and a thin line before it and
      -- before each line of the block, wrapped ones too. Folded, a ▸ is in the line's place.
      local bar = { "│ ", "NotedownOutputBar" }
      local label = { { "output", "NotedownOutputLabel" } }
      if block.title ~= "" then
        label = { { "✗ ", "NotedownError" }, { "output · " .. block.title, "NotedownError" } }
      elseif block.last == block.first + 1 then
        label = { { "output · nothing printed", "NotedownOutputLabel" } }
      end
      -- (one of nothing doesn't fold)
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
        add(row, from, false, {
          virt_text = { { (" "):rep(start - from) .. bar[1], bar[2] } },
          virt_text_pos = "inline",
          right_gravity = false,
        })
        if #line > 0 then
          add(row, 0, false, { end_col = #line, hl_group = "NotedownOutput", priority = 200 })
          add(row, 0, false, { virt_text = { bar }, virt_text_win_col = block.at,
            virt_text_repeat_linebreak = true, hl_mode = "combine" })
        end
      end
      add(block.last, 0, true, { end_col = #lines[block.last + 1], conceal_lines = "" })
    elseif kind.code then
      -- The >> line becomes a label (the language's icon and name), the code is
      -- highlighted, and the << line hidden. The code's lines stay as typed, so
      -- the cursor moves through them as through any text.
      local ok, devicons = pcall(require, "nvim-web-devicons")
      local icon, icon_hl
      if ok then icon, icon_hl = devicons.get_icon_by_filetype(kind.code) end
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
      -- A box around the lines: the top border over the >> line, "│ " before
      -- each line and "│" after the longest at the same window column on
      -- every line, and the bottom border over the <<. The lines are markdown
      -- (markdown.lua), so some of their text can be hidden; measured as
      -- typed, they still fit while the cursor is on them. The >> and << lines
      -- show as typed while the cursor is on them.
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
        add(row, math.min(start, #line:match("^ *")), false, {
          virt_text = { { "│ ", border } },
          virt_text_pos = "inline",
          right_gravity = false,
        })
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
      -- The title goes over the block (images/); without images its text shows.
      -- (A subtitle's >> and << lines look like the title's.)
      local markers = {}
      for _, inner in ipairs(block.inner or {}) do markers[inner.first], markers[inner.last] = true, true end
      for row = block.first + 1, block.last - 1 do
        if not markers[row] then add(row, 0, false, { end_col = #lines[row + 1], hl_group = "NotedownTitle" }) end
      end
    elseif kind.chart or kind.math or kind.video then
      -- The diagram, video or typeset formulas go over the block (images/);
      -- without images the source just shows.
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
      -- The bar and title in the kind's color on its tint, which is behind the
      -- whole block: the title line and every line in it, wrapped ones too.
      -- A callout in a callout draws its tint over the outer one's, and its bar
      -- after the outer one's bar.
      local hl = kind.fg
      local depth = #block.parents
      for row = block.first, block.followed and block.last or block.last - 1 do
        add(row, 0, false, { line_hl_group = kind.bg, priority = 100 + depth })
      end

      -- Title line: a bar and a space over the >>, then the rest hidden and
      -- the icon and title shown there.
      -- (In a list, the bar is put in with the title: what's over it is by the text's column.)
      if start == 0 then
        add(block.first, 0, true, {
          virt_text = { { BAR .. " ", hl } },
          virt_text_pos = "overlay",
        })
      else
        table.insert(title, 1, { BAR .. " ", hl })
        -- (and at its column, as a title's image hides what's before it)
        add(block.first, 0, true, { virt_text = { { BAR .. " ", hl } }, virt_text_win_col = block.at })
      end
      -- (Not while a theorem's title shows as an image, but for a folded one's: nvim would
      -- count the text when it wraps the line, and in a window wider than the image the
      -- number would be there twice.)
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

      -- Every line in between: a bar pushes the text over, and a second bar
      -- where the first is repeats on each wrapped line, which starts after
      -- the bars (set_list_pattern). The first goes before a list's indent
      -- (markdown.lua), so a list in a block is indented within the block.
      local around = block.parents[depth]
      for row = block.first + 1, block.last - 1 do
        -- (after the spaces that are its list item's, as many as there are)
        local spaces = #lines[row + 1]:match("^ *")
        local from = math.min(start, spaces)
        local pad = block.shift + start - from - (around and around.indent - math.min(around.indent, spaces) or 0)
        add(row, from, false, {
          virt_text = pad > 0 and { { (" "):rep(pad) }, { BAR .. " ", hl } } or { { BAR .. " ", hl } },
          virt_text_pos = "inline",
          right_gravity = false,
          priority = depth,
        })
        add(row, 0, false, {
          -- (the space too: nvim doesn't draw the tint under a wrapped
          -- line's indent)
          virt_text = { { BAR .. " ", hl } },
          virt_text_win_col = block.at,
          virt_text_repeat_linebreak = true,
        })
        if kind.text and #lines[row + 1] > 0 then
          -- (under any color the text has, but over a quote's, which
          -- markdown's parser takes it for)
          add(row, 0, false, { end_col = #lines[row + 1], hl_group = kind.text, priority = 95 })
        end
      end

      -- Text sits low in its row, so a tint ending right under the last line
      -- looks cut off. A strip of it, an eighth of a row, goes on the row below
      -- the << to leave about as much room as above the title. Only if that row
      -- is blank, so it takes no room of its own; it gives way with the <<.
      local below = lines[block.last + 2]
      if below and not below:find("%S") then
        add(block.last + 1, 0, { block.last, block.last }, {
          virt_text = { { ("▔"):rep(vim.o.columns), kind.edge } },
          virt_text_win_col = block.at,
          hl_mode = "combine",
          priority = 1, -- under the rule over the footnotes
        })
      end

      -- The << line takes no room. But before a joined block that's folded it's the
      -- blank line between them, which can't be drawn over a folded line.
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
end

return M
