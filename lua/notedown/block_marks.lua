-- Draws >> blocks (blocks.lua): callouts and theorems, code and its output, and boxes. Images
-- cover the others (images/).

local blocks = require("notedown.blocks")

local M = {}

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
        add(row, block.at + blocks.BAR_WIDTH)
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

-- The functions below draw a block, or a part of one. `note` has:
--
--   buf, scan, lines  the note, its scan (blocks.lua) and the lines in it
--   add               adds a mark (render.lua)
--   pictures          pictures(row, color) returns the function that draws the math on a row
--                     (pieces.lua)
--   covers            covers(row) returns whether a bar goes over spaces that autoindent.lua
--                     added. Else it has to be added before the text.
--   devicons          the plugin nvim-web-devicons, or false if it isn't installed

-- Moves a block in a list item to the right, in line with the item's text.
local function draw_indent(note, block)
  local add, lines, kind, start = note.add, note.lines, block.kind, block.indent
  if block.shift > 0 then
    -- For callouts, draw_bars does this for the lines inside, since their background starts
    -- at the bar.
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
end

local function draw_output(note, block)
  local add, lines, start = note.add, note.lines, block.indent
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
    local before = (" "):rep(start - from) .. (note.covers(row) and "" or bar[1])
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
end

-- The icon of a language and its highlight group.
local function language_icon(note, filetype)
  -- Only look for the plugin once, since that's slow if it isn't installed.
  if note.devicons == nil then
    local ok, found = pcall(require, "nvim-web-devicons")
    note.devicons = ok and found
  end
  if note.devicons then return note.devicons.get_icon_by_filetype(filetype) end
end

local function draw_code(note, block)
  local add, lines, kind, start = note.add, note.lines, block.kind, block.indent
  -- Replace the >> line with the language's icon and name, highlight the code, and
  -- hide the << line. The code itself isn't changed.
  local icon, icon_hl = language_icon(note, kind.code)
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
    }, nil, function() return run.ready(note.buf, block.first) end)
  end
  local code = blocks.inside(note.scan, block)
  for _, hl in ipairs(require("notedown.code").highlights(kind, code)) do
    local cut = #lines[block.first + 2 + hl[1]] - #code[hl[1] + 1]
    add(block.first + 1 + hl[1], cut + hl[2], false, { end_col = cut + hl[3], hl_group = hl[4] })
  end
  add(block.last, 0, true, { end_col = #lines[block.last + 1], conceal_lines = "" })
end

local function draw_box(note, block)
  local add, lines, start = note.add, note.lines, block.indent
  -- Draw the top of the box over the >> line, the bottom over the <<, and a border
  -- on both sides of each line. Its width is measured from the text as typed, so
  -- that it still fits when the cursor is on a line and its hidden characters show.
  local width = vim.api.nvim_strwidth(lines[block.first + 1]) - start - 4
  local listed = false -- whether the row is in a list, which markdown.lua indents
  for row = block.first + 1, block.last - 1 do
    local line = lines[row + 1]
    if line:find("%S") then
      if require("notedown.lists").parse(line) then
        listed = true
      elseif not lines[row]:find("%S") and #line:match("^ *") <= start then
        listed = false
      end
    end
    width = math.max(width, vim.api.nvim_strwidth((line:gsub("^ *", function(all) return all:sub(start + 1) end)))
      + (listed and blocks.LIST_SHIFT or 0))
  end
  local border = "NotedownBoxBorder"
  add(block.first, start, true, {
    virt_text = { { "┌" .. ("─"):rep(width + 2) .. "┐", border } },
    virt_text_pos = "overlay",
    hl_mode = "combine",
  })
  for row = block.first + 1, block.last - 1 do
    local line = lines[row + 1]
    if note.covers(row) then
      add(row, 0, false, { virt_text = { { "│ ", border } }, virt_text_win_col = block.at, hl_mode = "combine" })
    else
      add(row, math.min(start, #line:match("^ *")), false, {
        virt_text = { { "│ ", border } },
        virt_text_pos = "inline",
        right_gravity = false,
        priority = 60, -- between the indent of the item it's in, and that of a list in it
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
end

local function draw_banner(note, block)
  local add, lines = note.add, note.lines
  -- The image of the title covers the block (images/). Without images, color its
  -- text, except for the >> and << lines of subtitles.
  local markers = {}
  for _, inner in ipairs(block.inner or {}) do markers[inner.first], markers[inner.last] = true, true end
  for row = block.first + 1, block.last - 1 do
    if not markers[row] then add(row, 0, false, { end_col = #lines[row + 1], hl_group = "NotedownTitle" }) end
  end
end

-- The icon and title of a callout, or the name and title of a theorem.
local function callout_title(note, block)
  local kind = block.kind
  if kind.theorem then
    return { { " " .. block.tag .. " ", "NotedownTheoremTag" }, { " ", kind.fg }, { block.rest, "NotedownTheoremTitle" } }
  end
  if block.title == "" then return { { kind.icon .. " " .. kind.title, kind.fg } } end
  local first = note.lines[block.first + 1]
  local at = #first:gsub("%s+$", "") - #block.title + 1
  local pieces = require("notedown.pieces")
  local shown = pieces.render(first, at, #first, {}, pieces.math(first), note.pictures(block.first, kind.fg), kind.fg)
  return pieces.on_tint(kind, vim.list_extend({ { kind.icon .. " ", kind.fg } }, vim.tbl_map(pieces.chunk, shown)))
end

local function draw_background(note, block)
  local add, kind, depth = note.add, block.kind, #block.parents
  -- Give every line from the title to the last one the callout's background. A
  -- nested callout draws its background over the outer one's, and its bar after the
  -- outer bar.
  for row = block.first, block.followed and block.last or block.last - 1 do
    add(row, 0, false, { line_hl_group = kind.bg, priority = 100 + depth })
  end
end

local function draw_title(note, block)
  local add, lines, kind, start, hl = note.add, note.lines, block.kind, block.indent, block.kind.fg
  local title = callout_title(note, block)
  -- Cover the >> with a bar and hide the rest, then add the icon and title. In a list
  -- item, the bar is added together with the title.
  if start == 0 then
    add(block.first, 0, true, {
      virt_text = { { blocks.BAR .. " ", hl } },
      virt_text_pos = "overlay",
    })
  else
    table.insert(title, 1, { blocks.BAR .. " ", hl })
    -- Also draw it at its column, since a title's image hides the text before it.
    add(block.first, 0, true, { virt_text = { { blocks.BAR .. " ", hl } }, virt_text_win_col = block.at })
  end
  -- Hide a theorem's title while its image shows. Otherwise Neovim would count it
  -- when wrapping, and the number could show twice. A folded title is always text.
  local as_text = kind.theorem and function(closed_at)
    return closed_at(block.first) ~= nil or not require("notedown.images").shown_at(note.buf, block.first)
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
end

-- Draws the bar of the lines inside.
local function draw_bars(note, block)
  local add, lines, kind, start, depth, hl = note.add, note.lines, block.kind, block.indent, #block.parents, block.kind.fg
  -- Add a bar before the text, and draw a second one over it that repeats on wrapped
  -- lines (set_list_pattern indents those). The first bar goes before a list's indent, so
  -- that lists are indented inside the block.
  local around = block.parents[depth]
  for row = block.first + 1, block.last - 1 do
    -- Start after the spaces that belong to the list item.
    local spaces = #lines[row + 1]:match("^ *")
    local from = math.min(start, spaces)
    local pad = block.shift + start - from - (around and around.indent - math.min(around.indent, spaces) or 0)
    local before = { pad > 0 and { (" "):rep(pad) } or nil }
    if not note.covers(row) then before[#before + 1] = { blocks.BAR .. " ", hl } end
    if #before > 0 then
      add(row, from, false, { virt_text = before, virt_text_pos = "inline", right_gravity = false, priority = depth })
    end
    add(row, 0, false, {
      -- Include the space, because Neovim doesn't draw the background below a
      -- wrapped line's indent. The rest of the indent is filled at the end of this file.
      virt_text = { { blocks.BAR .. " ", hl } },
      virt_text_win_col = block.at,
      virt_text_repeat_linebreak = true,
    })
    if kind.text and #lines[row + 1] > 0 then
      -- Below any other color of the text, but above a quote's, since markdown's
      -- parser sees these lines as a quote.
      add(row, 0, false, { end_col = #lines[row + 1], hl_group = kind.text, priority = 95 })
    end
  end
end

-- Draws the << line and the edge below it.
local function draw_end(note, block)
  local add, lines, kind, hl = note.add, note.lines, block.kind, block.kind.fg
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
    add(block.last, 0, true, { virt_text = { { blocks.BAR .. " ", hl } }, virt_text_pos = "overlay" }, nil, next_folded)
  end
end

local function draw_callout(note, block)
  draw_background(note, block)
  draw_title(note, block)
  draw_bars(note, block)
  draw_end(note, block)
end

-- The number of a formula, while its text shows. Its image has one too (images/).
local function draw_number(note, block)
  note.add(block.first, 0, false, {
    virt_text = { { "(" .. block.number .. ") ", "NotedownNumber" } },
    virt_text_pos = "right_align",
  }, nil, function() return not require("notedown.images").shown_at(note.buf, block.first) end)
end

-- Adds the marks for render.lua. `pictures` is described above.
function M.marks(buf, scan, add, pictures)
  -- A bar goes over spaces that autoindent.lua added, if there are any left on the row, and
  -- else before the text. Either way it's drawn at its column too, on every screen row.
  local left = {}
  local function covers(row)
    left[row] = left[row] or scan.pad[row]
    if left[row] < blocks.BAR_WIDTH then return false end
    left[row] = left[row] - blocks.BAR_WIDTH
    return true
  end
  set_list_pattern(buf, scan)
  require("notedown.theorems").list(buf, scan)

  local note = { buf = buf, scan = scan, lines = scan.lines, add = add, pictures = pictures, covers = covers }
  for _, block in ipairs(scan.blocks) do
    local kind = block.kind
    draw_indent(note, block)
    if kind.output then
      draw_output(note, block)
    elseif kind.code then
      draw_code(note, block)
    elseif kind.box then
      draw_box(note, block)
    elseif kind.banner then
      draw_banner(note, block)
    elseif kind.bg then
      draw_callout(note, block)
    elseif block.number then
      draw_number(note, block)
    end
    -- An image covers the others (images/). Without images, their text shows.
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

-- Fills the indent of wrapped lines in callouts with the background, below the bars. A mark
-- shows from the screen row its column is on, so it has to be on the second one: on the
-- first, it would cover the bullet. Where that starts depends on the window and on which
-- marks are hidden, so look it up while drawing.
local ns = vim.api.nvim_create_namespace("notedown.block_marks")
-- From Neovim 0.13, lines wrap without their concealed text, but virtcol() still counts it.
local CONCEAL_WRAPS = vim.fn.has("nvim-0.13") == 1
local width -- of the window being drawn
vim.api.nvim_set_decoration_provider(ns, {
  on_win = function(_, win, buf)
    if not require("notedown.render").shows(buf) or not next(blocks.scan(buf).note) then return false end
    width = require("notedown.window").text_width(win)
  end,
  on_line = function(_, win, buf, row)
    local kind = blocks.scan(buf).note[row]
    if not kind or width < 1 or vim.fn.virtcol({ row + 1, "$" }, false, win) - 1 <= width then return end
    local col = vim.fn.virtcol2col(win, row + 1, width + 1)
    local indent = vim.fn.virtcol({ row + 1, col }, true, win)[1] - 1 - width
    if indent <= 0 then return end
    if CONCEAL_WRAPS then
      local size = vim.api.nvim_win_text_height(win, { start_row = row, start_vcol = 0, end_row = row, max_height = 1 })
      if size.all <= 1 then return end
      col = vim.fn.virtcol2col(win, row + 1, size.end_vcol + 1)
    end
    vim.api.nvim_buf_set_extmark(buf, ns, row, col - 1, {
      virt_text = { { (" "):rep(indent), kind.bg } },
      virt_text_win_col = 0,
      virt_text_repeat_linebreak = true,
      priority = 1,
      ephemeral = true,
    })
  end,
})

return M
