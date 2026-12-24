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
--   latex     formulas, one per line
--   tikz      a drawing. \begin{tikzpicture} is optional.
--   mermaid   a diagram
--   image     the path or URL of a picture. The lines after it are its caption.
--             After the tag there can be its width, as a percentage of the text's, and
--             left, right or center.
--   video     the path of a video. After the tag there can be auto, loop and mute.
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
  title     = { banner = 2.25 }, -- its size, relative to the text
  subtitle  = { banner = 1.5 },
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

-- Sets 'formatlistpat'. Lines in callouts and outputs have a bar that isn't part of the
-- text, so no general pattern can match them. For each of those lines, we add a pattern
-- that matches the start of exactly that line, and is longer by the width of the bars.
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

-- What M.scan returns, by buffer. It's read from the note's lines once per change. Rows
-- are from 0:
--
--   lines     the buffer's lines
--   blocks    a list of { first, last, kind, title, ... }, with inner blocks first:
--               parents  the callouts around it, outermost first
--               inner    the subtitles in a title; for those, `within` is the title
--               indent   the spaces before its >>, if it's in a list item
--               shift    how far that list item is indented by markdown.lua
--               at       the column where it's drawn
--   open      the blocks that have no <<, outermost first
--   block     the rows of all blocks, including >> and <<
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

local function read(lines)
  local scan = { lines = lines, blocks = {}, block = {}, verbatim = {}, code = {}, note = {}, indent = {},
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
  for i, line in ipairs(lines) do
    local row = i - 1
    local open = stack[#stack]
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
  -- Outer blocks first, so that inner ones replace them.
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

-- Whether the row is a >> line without a << of its own: it has none, or it took the one
-- of another block.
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

-- For the highlight queries (queries.lua): whether the row is code in a >> block.
-- Always false in buffers that aren't rendered.
function M.is_code(buf, row)
  return scans[buf] ~= nil and M.scan(buf).code[row] == true
end

-- The callouts around the row, outermost first.
function M.callouts(scan, row)
  local list = {}
  for _, block in ipairs(scan.blocks) do
    if block.kind.bg and row > block.first and row < block.last then list[#list + 1] = block end
  end
  table.sort(list, function(a, b) return #a.parents < #b.parents end)
  return list
end

vim.api.nvim_create_autocmd("BufUnload", {
  group = vim.api.nvim_create_augroup("notedown.blocks", { clear = true }),
  callback = function(ev) scans[ev.buf] = nil end,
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
      -- The image of the title covers the block (images/). Without images, color its
      -- text, except for the >> and << lines of subtitles.
      local markers = {}
      for _, inner in ipairs(block.inner or {}) do markers[inner.first], markers[inner.last] = true, true end
      for row = block.first + 1, block.last - 1 do
        if not markers[row] then add(row, 0, false, { end_col = #lines[row + 1], hl_group = "NotedownTitle" }) end
      end
    elseif kind.chart or kind.math or kind.video or kind.picture then
      -- An image covers the block (images/). Without images, its text shows.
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
        add(row, from, false, {
          virt_text = pad > 0 and { { (" "):rep(pad) }, { BAR .. " ", hl } } or { { BAR .. " ", hl } },
          virt_text_pos = "inline",
          right_gravity = false,
          priority = depth,
        })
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
end

return M
