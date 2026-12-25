-- Exports a note to PDF, for :export. We make an HTML page and Chrome prints it.
-- export_box.lua asks where to save it.
--
-- The page uses the same parts as the note on the screen: text with its marks
-- (pieces.lua), the colors of highlight groups (highlights.lua), and the PDFs that
-- formulas and drawings are made from (images/convert.lua), so they're sharp at any
-- size. It uses the current theme, or Print, which is black, white and gray.
--
-- The page is made twice: first to find out which images it needs, then again with
-- them.

local convert = require("notedown.images.convert")
local highlights = require("notedown.highlights")
local pieces = require("notedown.pieces")
local theorems = require("notedown.theorems")

local M = {}

-- Programs that can print it.
local BROWSERS = { "google-chrome-stable", "google-chrome", "chromium", "chromium-browser", "brave", "microsoft-edge",
  "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome", "/Applications/Chromium.app/Contents/MacOS/Chromium" }

-- The height of a terminal row relative to its font size. A line of math's PDF is as
-- tall.
local ROW = 1.32
local EM = ROW / convert.LINE -- the size of one of LaTeX's points, in em

local BULLETS = { "●", "○", "■", "□" }
local CODE = "@markup.raw.notedown_inline"

function M.browser()
  for _, name in ipairs(BROWSERS) do
    if vim.fn.executable(name) == 1 then return name end
  end
end

-- What's missing for exporting, or nil.
function M.missing()
  if not M.browser() then return "needs Google Chrome or Chromium, which isn't installed" end
  if vim.fn.executable("pdftocairo") == 0 then return "needs pdftocairo (poppler), which isn't installed" end
end

local function escape(text) return (text:gsub("[&<>\"]", { ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;", ['"'] = "&quot;" })) end

local function hex(color) return color and ("#%06x"):format(color) end

-- The CSS for a list of highlight groups. Later ones win.
local function css(groups)
  local all = {}
  for _, name in ipairs(groups) do
    for key, value in pairs(highlights.get(name)) do all[key] = value end
  end
  local fg, bg = hex(all.fg), hex(all.bg)
  if all.reverse then fg, bg = bg or hex(highlights.page()), fg end
  local lines = (all.underline and "underline " or "") .. (all.strikethrough and "line-through" or "")
  return (fg and "color:" .. fg .. ";" or "") .. (bg and "background:" .. bg .. ";" or "")
    .. (all.bold and "font-weight:bold;" or "") .. (all.italic and "font-style:italic;" or "")
    .. (lines ~= "" and "text-decoration:" .. lines .. ";" or "")
end

-- The page ------------------------------------------------------------------

-- The state while making a page:
--
--   buf, scan      the note (blocks.lua)
--   marks          the marks on its text, by row
--   asset(source)  returns the image for a source, or nil in the first round
--   raw            pieces of HTML that were replaced by a placeholder in the text
--   wrong          what couldn't be made
local Page = {}
Page.__index = Page

-- Keeps HTML aside, and returns a placeholder for it made of bytes that notes don't
-- contain.
function Page:keep(html)
  self.raw[#self.raw + 1] = html
  return "\1" .. #self.raw .. "\2"
end

local function image(asset, style, alt)
  return ('<img src="%s" alt="%s" style="%s">'):format(require("notedown.uri").from_fname(asset.path), escape(alt or ""), style)
end

-- Math in a line of text, in a color.
function Page:math(tex, color)
  local asset = self.asset({ kind = "inline", text = tex }, color)
  if not asset then return { "$" .. tex .. "$", {}, 1, image = true } end
  if asset.problem then return { "$" .. tex .. "$", { "NotedownError" }, 1, image = true } end
  -- Center math that is taller than a line, like fractions.
  local tall = asset.height > convert.LINE + 0.5
  return { self:keep(image(asset, ("width:%.3fem;height:%.3fem;vertical-align:%s"):format(asset.width * EM, asset.height * EM,
    tall and "middle" or ("%.3fem"):format(-convert.DEPTH * EM)), tex)), {}, 1, image = true }
end

-- Converts pieces (pieces.lua) to HTML. `at` is what they're in, with the kind of the
-- callout or theorem.
function Page:pieces(list, at)
  local out = {}
  for _, piece in ipairs(list) do
    local groups = piece[2]
    if at.kind and vim.list_contains(groups, CODE) then groups = vim.list_extend(vim.list_slice(groups), { at.kind.shade }) end
    local style = #groups > 0 and css(groups) or ""
    local class = vim.list_contains(groups, CODE) and ' class="code"' or ""
    -- Handle placeholders separately, since they can start or end a link.
    for text, id in (piece[1] .. "\1\2"):gmatch("([^\1]*)\1(%d*)\2") do
      if text ~= "" then
        text = escape(text):gsub("\n", "<br>\n")
        out[#out + 1] = style ~= "" and ('<span%s style="%s">%s</span>'):format(class, style, text) or text
      end
      if id ~= "" then out[#out + 1] = self.raw[tonumber(id)] end
    end
  end
  return table.concat(out)
end

-- The text of some rows as HTML. `slices` are { row, from, to }, in bytes from 0. Keeps
-- the line breaks.
function Page:text(slices, at)
  local text, marks, spans = "", {}, {}
  for _, slice in ipairs(slices) do
    local row, from, to = slice[1], slice[2], slice[3]
    local line = self.scan.lines[row + 1]:sub(from + 1, to)
    local offset = #text - from
    for _, mark in ipairs(self.marks[row] or {}) do
      local end_col = mark.opts.end_col
      if mark.col >= from and mark.col <= to and (not end_col or end_col <= to) then
        marks[#marks + 1] = { col = mark.col + offset, typed = mark.typed,
          opts = vim.tbl_extend("force", mark.opts, { end_col = end_col and end_col + offset }) }
      end
    end
    for _, span in ipairs(pieces.math(line)) do spans[#spans + 1] = { span[1] + #text, span[2] + #text, span[3] } end
    text = text .. line .. "\n"
  end
  return self:line(text, marks, spans, at)
end

function Page:line(text, marks, spans, at)
  local list = pieces.render(text, 1, #text, marks, spans, function(tex) return self:math(tex, at.color) end)
  return (self:pieces(list, at):gsub("<br>\n$", ""):gsub("<br>\n(</span>)$", "%1"):gsub("<br>\n(</a>)$", "%1"))
end

-- Text that isn't in the note's rows by itself, like a theorem's name.
function Page:words(text, at) return self:line(text .. "\n", {}, pieces.math(text), at) end

-- An image on its own, centered on the page. `share` and `align` are from find.lua.
function Page:display(source, rows, at, share, align)
  local asset = self.asset(source, at.color)
  if not asset then return "" end
  if asset.problem then return self:typed(rows[1], rows[2]) end
  local style
  if share then
    style = ("width:%d%%"):format(share * 100 + 0.5)
  elseif source.kind == "latex" or source.kind == "tikz" then
    style = ("width:%.3fem"):format(asset.width * EM)
  else
    style = ("width:%.1fpx;max-width:%s"):format(asset.width, source.kind == "mermaid" and "100%" or "80%")
  end
  return ('<div class="display" style="text-align:%s">'):format(align or "center") .. image(asset, style, source.text) .. "</div>"
end

function Page:typed(first, last)
  return '<pre class="typed">' .. escape(table.concat(vim.list_slice(self.scan.lines, first + 1, last + 1), "\n")) .. "</pre>"
end

function Page:code(block)
  local lines = require("notedown.blocks").inside(self.scan, block)
  local by_row = {}
  for _, hl in ipairs(require("notedown.blocks").highlights(block.kind, lines)) do
    by_row[hl[1]] = by_row[hl[1]] or {}
    table.insert(by_row[hl[1]], hl)
  end
  local out = {}
  for i, line in ipairs(lines) do
    local at, parts = 0, {}
    for _, hl in ipairs(by_row[i - 1] or {}) do
      parts[#parts + 1] = escape(line:sub(at + 1, hl[2]))
      parts[#parts + 1] = ('<span style="%s">%s</span>'):format(css({ hl[4] }), escape(line:sub(hl[2] + 1, hl[3])))
      at = hl[3]
    end
    parts[#parts + 1] = escape(line:sub(at + 1))
    out[i] = table.concat(parts)
  end
  if block.kind.output then
    local label = block.title ~= "" and "✗ output · " .. block.title or #lines == 0 and "output · nothing printed" or "output"
    return ('<div class="output"><div class="label" style="%s">%s</div><pre style="%s">%s</pre></div>'):format(
      css({ block.title ~= "" and "NotedownError" or "NotedownOutputLabel" }), escape(label), css({ "NotedownOutput" }), table.concat(out, "\n"))
  end
  return ('<div class="codeblock"><div class="label" style="%s">%s</div><pre>%s</pre></div>'):format(css({ "NotedownCodeLabel" }),
    escape(block.kind.name), table.concat(out, "\n"))
end

function Page:banner(source)
  local out = {}
  for _, part in ipairs(source.parts) do
    out[#out + 1] = type(part) == "table" and self:banner(part)
      or "<div>" .. self:words(part, { color = "NotedownTitle" }) .. "</div>"
  end
  return ('<div class="banner"><div class="%s" style="font-size:%.3frem">%s</div></div>'):format(source.boxed and "boxed" or "",
    source.scale * require("notedown.config").get("title_size"), table.concat(out))
end

-- A callout or theorem.
function Page:callout(block)
  local kind = block.kind
  local line = self.scan.lines[block.first + 1]
  local head
  if kind.theorem then
    head = ('<div class="head" style="font-size:%.2frem"><span class="tag" style="%s">%s</span>%s%s</div>'):format(kind.size,
      css({ "NotedownTheoremTag" }), escape(block.tag),
      block.rest ~= "" and ' <span class="name">' .. self:words(block.rest, { color = kind.fg }) .. "</span>" or "",
      block.number and ('<span class="number">(%s)</span>'):format(block.number) or "")
  else
    local title = block.title ~= "" and #line:gsub("%s+$", "") - #block.title + 1
    head = ('<div class="head" style="color:%s">%s %s</div>'):format(hex(highlights.get(kind.fg).fg), kind.icon,
      title and self:text({ { block.first, title - 1, #line } }, { kind = kind }) or escape(kind.title))
  end
  local inside = self:flow(block.first + 1, block.last - 1, { kind = kind })
  if kind.proof then
    -- Put it at the end of the last line, if that's text.
    local before, after = inside:match("^(.*)(</p>%s*)$")
    local mark = '<span class="end">' .. theorems.END .. "</span>"
    inside = before and before .. mark .. after or inside .. '<p class="ending">' .. mark .. "</p>"
  end
  return ('<div id="r%d" class="callout%s%s" style="border-color:%s;background:%s;%s">%s%s</div>'):format(block.first,
    block.joined and " joined" or "", block.followed and " followed" or "", hex(highlights.get(kind.fg).fg),
    hex(highlights.get(kind.bg).bg), kind.text and css({ kind.text }) or "", head, inside)
end

function Page:boxed(block)
  local out = {}
  for row = block.first + 1, block.last - 1 do
    local line = self.scan.lines[row + 1]
    local hashes = line:match("^#+%s+")
    out[#out + 1] = (hashes and "<b>" or "") .. self:text({ { row, hashes and #hashes or 0, #line } }, {}) .. (hashes and "</b>" or "")
  end
  return ('<div class="boxed" style="%s">%s</div>'):format(css({ "NotedownBoxText" }), table.concat(out, "<br>\n"))
end

function Page:block(block, at)
  local kind = block.kind
  if kind.bg then return self:callout(block) end
  if kind.code then return self:code(block) end
  if kind.box then return self:boxed(block) end
  local item = self.items[block.first]
  if not item then return self:typed(block.first, block.last) end
  if kind.banner then return self:banner(item.source) end
  local shown = self:display(item.source, { block.first, block.last }, at, item.share, item.align)
  if block.number then
    return ('<div id="r%d" class="equation">%s<span class="number">(%s)</span></div>'):format(block.first, shown, block.number)
  end
  if not item.caption then return shown end
  -- Also in the first round, which finds the caption's math.
  local color, asset = "NotedownImageCaption", self.asset(item.source)
  local caption = ('<div class="caption" style="%stext-align:%s">%s</div>'):format(css({ color }), item.align, self:words(item.caption, { color = color }))
  return asset and asset.problem and shown or shown .. caption
end

function Page:table(found, at)
  local out = {}
  for row = found.first, found.last do
    if row ~= found.first + 1 then
      local cells = {}
      for i, align in ipairs(found.align) do
        local cell = found.cells[row][i]
        local name = row == found.first and "th" or "td"
        cells[i] = ('<%s style="text-align:%s">%s</%s>'):format(name, align,
          cell and self:text({ { row, cell[1] - 1, cell[2] } }, at) or "", name)
      end
      out[#out + 1] = "<tr>" .. table.concat(cells) .. "</tr>"
      if row == found.first then out[#out] = "<thead>" .. out[#out] .. "</thead><tbody>" end
    end
  end
  return (found.center and '<table class="center">' or "<table>") .. table.concat(out, "\n") .. "</tbody></table>"
end

-- Lines of text. A formula on its own isn't in a paragraph.
function Page:paragraph(slices, at, tag)
  local out, figures, left = {}, {}, {}
  local function finish()
    if #left > 0 then out[#out + 1] = (tag or "<p>") .. self:text(left, at) .. "</p>" end
    vim.list_extend(out, figures)
    left, figures = {}, {}
  end
  for _, slice in ipairs(slices) do
    local alone = false
    for _, item in ipairs(self.inline[slice[1]] or {}) do
      local line = self.scan.lines[slice[1] + 1]
      local only = not (line:sub(slice[2] + 1, item.col) .. line:sub(item.end_col + 1)):find("%S")
      if only and item.source.kind == "latex" then
        figures[#figures + 1] = self:display(item.source, { slice[1], slice[1] }, at)
        alone = true
      end
    end
    if alone then
      local shown = figures
      figures = {}
      finish()
      vim.list_extend(out, shown)
    else
      left[#left + 1] = slice
    end
  end
  finish()
  return table.concat(out, "\n")
end

-- Whether the line is a horizontal line: ---, *** or ___.
local function across(line)
  local bare = line:gsub("%s", "")
  return bare:find("^%-%-%-+$") or bare:find("^%*%*%*+$") or bare:find("^___+$")
end

-- Converts rows to HTML. The first line of each part decides what it is.
function Page:flow(first, last, at)
  local lines, scan = self.scan.lines, self.scan
  local parse = require("notedown.lists").parse
  -- open: the list items around the row, with how many items each contains so far. top:
  -- the same for the list itself.
  local out, open, top = {}, {}, {}
  local function starts(row)
    local line = lines[row + 1]
    return self.gone[row] or across(line) and not line:find("-", 1, true) or self.blocks[row] or scan.fenced[row] or self.tables[row] or self.definitions[row] or not line:find("%S")
      or line:find("^#+%s") and #line:match("^#+") <= 6 or line:find("^%s*>") or parse(line)
  end
  -- The rows from `row` up to the next one that starts something else.
  local function lines_from(row, from)
    local slices = { { row, from, #lines[row + 1] } }
    while row < last and not starts(row + 1) do
      row = row + 1
      slices[#slices + 1] = { row, #lines[row + 1]:match("^%s*"), #lines[row + 1] }
    end
    return slices, row + 1
  end
  local row = first
  while row <= last do
    local line = lines[row + 1]
    local block, found = self.blocks[row], self.tables[row]
    local indent = #line:match("^%s*")
    local item = not (block or found or scan.fenced[row]) and parse(line)
    if not item and line:find("%S") and indent == 0 then open, top = {}, {} end
    if self.gone[row] then
      row = row + 1
    elseif block and block.last <= last then
      local html = self:block(block, at)
      -- In a list item, line it up with the item's text.
      local inside = block.shift > 0 or block.indent > 0 and #open > 0
      out[#out + 1] = inside and ('<div style="margin-left:%.1fem">%s</div>'):format(math.max(0, #open - 1) * 1.8 + 3, html) or html
      row = block.last + 1
    elseif scan.fenced[row] then
      local from = row
      while row < last and scan.fenced[row + 1] do row = row + 1 end
      out[#out + 1] = self:typed(from, row)
      row = row + 1
    elseif found then
      out[#out + 1] = self:table(found, at)
      row = found.last + 1
    elseif self.definitions[row] then
      local note = self.definitions[row]
      local slices = { { row, #line - #note.text, #line } }
      for r = row + 1, note.last do slices[#slices + 1] = { r, #lines[r + 1]:match("^%s*"), #lines[r + 1] } end
      out[#out + 1] = ('%s<div class="footnote" id="f%d" style="%s"><span class="mark">%s.</span>%s</div>'):format(
        not self.ruled and '<div class="rule"></div>' or "", note.number or 0, css({ "NotedownFootnote" }), note.number or "–",
        self:text(slices, at))
      self.ruled = true
      row = note.last + 1
    elseif not line:find("%S") then
      row = row + 1
    elseif line:find("^#+%s") and #line:match("^#+") <= 6 then
      local level = #line:match("^#+")
      local group = "NotedownH" .. level
      local from = #line:match("^#+%s+")
      local bar = level > 2 and not self.gray and highlights.get(group .. "Bg").bg
      out[#out + 1] = ('<h%d id="r%d" style="color:%s;%s">%s</h%d>'):format(level, row, hex(highlights.get(group).fg) or "inherit",
        bar and "background:" .. hex(bar) or "", self:text({ { row, from, #line:gsub("%s+#*%s*$", "") } }, { color = group }), level)
      row = row + 1
    elseif across(line) and (not line:find("-", 1, true) or row == first or not lines[row]:find("%S")) then
      out[#out + 1] = ('<hr style="border-color:%s">'):format(hex(highlights.get("NotedownDash").fg) or "gray")
      row = row + 1
    elseif line:find("^%s*>") then
      -- Take the lines with as many > as the first.
      local slices, depth = {}, nil
      while row <= last and lines[row + 1]:find("^%s*>") and not self.blocks[row] do
        local marks = lines[row + 1]:match("^[%s>]*")
        local deep = select(2, marks:gsub(">", ""))
        if depth and deep ~= depth then break end
        depth = deep
        if #marks < #lines[row + 1] then slices[#slices + 1] = { row, #marks, #lines[row + 1] } end
        row = row + 1
      end
      local bar = ('<div class="quote" style="border-color:%s">'):format(hex(highlights.get("NotedownQuote").fg) or "gray")
      out[#out + 1] = bar:rep(depth) .. self:paragraph(slices, at) .. ("</div>"):rep(depth)
    elseif item then
      while #open > 0 and item.indent < open[#open].content do open[#open] = nil end
      local parent = open[#open] or top
      parent.items = item.number and (parent.items or 0) + 1 or 0
      item.level = #open + 1
      open[#open + 1] = item
      local mark
      if item.box then
        mark = item.box:sub(2, 2) == "x" and '<span class="box">✓</span>' or '<span class="box"></span>'
      elseif item.number then
        mark = (item.number > 1 and item.number or parent.items) .. "."
      else
        mark = BULLETS[(item.level - 1) % #BULLETS + 1]
      end
      local slices, after = lines_from(row, item.start)
      out[#out + 1] = ('<div class="item" style="margin-left:%.1fem"><span class="mark%s">%s</span>%s</div>'):format(
        item.kind == "box" and (item.level - 1) * 1.8 or (item.level - 1) * 1.8 + 1, item.number and "" or " bullet", mark,
        self:paragraph(slices, at))
      row = after
    else
      local slices
      slices, row = lines_from(row, indent)
      -- Indented text after a blank line belongs to the list item.
      local inside = #open > 0 and ('<p style="margin-left:%.1fem">'):format((#open - 1) * 1.8 + 3) or nil
      out[#out + 1] = self:paragraph(slices, at, inside)
    end
  end
  return table.concat(out, "\n")
end

-- Collects the marks on the text by row, and the targets of links.
function Page:read()
  local buf, scan = self.buf, self.scan
  local function put(row, mark)
    self.marks[row] = self.marks[row] or {}
    table.insert(self.marks[row], mark)
  end
  local function add(row, col, typed, opts)
    if opts.end_row and opts.end_row ~= row then return end
    put(row, { col = col, typed = typed, opts = opts })
  end
  require("notedown.markdown").marks(buf, scan, add)
  require("notedown.typography").marks(scan, function(row, col, typed, opts)
    -- Remove the padding that fills the space of the typed text.
    local text = vim.trim(opts.virt_text[1][1])
    opts.virt_text = { { text == "——" and "—" or text } }
    opts.virt_text_pos = "inline"
    add(row, col, typed, opts)
  end)
  -- Leave out comments, and rows that have nothing else.
  for _, comment in ipairs(require("notedown.markdown").comments(scan)) do
    local row, from, to = unpack(comment)
    add(row, from - 1, true, { end_col = to - 1, conceal = "" })
    local line = self.rest[row] or scan.lines[row + 1]
    self.rest[row] = line:sub(1, from - 1) .. (" "):rep(to - from) .. line:sub(to)
    self.gone[row] = not self.rest[row]:find("%S") or nil
  end
  local footnotes, links = require("notedown.footnotes"), require("notedown.links")
  footnotes.marks(scan, add)
  links.marks(buf, scan, add)

  local function around(row, from, to_row, to, href)
    put(row, { col = from, opts = { virt_text = { { self:keep(('<a href="%s">'):format(escape(href))) } }, virt_text_pos = "inline" } })
    put(to_row, { col = to, opts = { virt_text = { { self:keep("</a>") } }, virt_text_pos = "inline" } })
  end
  for _, link in ipairs(links.list(buf, scan)) do
    -- Skip links to the user's files, which aren't there where the PDF is read.
    local url, row = links.place(buf, link)
    if link.source then
      around(link.row, link.col, link.row, link.end_col, "#c" .. link.number)
    elseif link.row == link.end_row and (url or row) then around(link.row, link.col, link.row, link.end_col, url or "#r" .. row) end
  end
  self.cited = links.cited(buf, scan)
  local notes = footnotes.read(scan)
  for _, def in ipairs(notes.defs) do
    self.definitions[def.row] = { text = def.text, last = def.last, number = not def.extra and notes.number[def.label] or nil }
  end
  for _, ref in ipairs(notes.refs) do
    around(ref.row, ref.col, ref.row, ref.end_col, "#f" .. notes.number[ref.label])
  end

  theorems.list(buf, scan)
  for _, block in ipairs(scan.blocks) do
    if not block.within then self.blocks[block.first] = block end
  end
  for _, found in ipairs((require("notedown.tables").find(scan))) do self.tables[found.first] = found end
  for _, item in ipairs(require("notedown.images.find").items(buf)) do
    if item.block then
      self.items[item.first] = item
    elseif item.type == "math" then
      self.inline[item.first] = self.inline[item.first] or {}
      table.insert(self.inline[item.first], item)
    end
  end
end

local STYLE = [[
@page { size: Letter; margin: 19mm 20mm 20mm; background: BG;
  @bottom-center { content: counter(page) " / " counter(pages); color: DIM; font: 8pt FONT; } }
html { background: BG; color: FG; font: 10pt/1.55 FONT; -webkit-print-color-adjust: exact; print-color-adjust: exact;
  font-variant-ligatures: none; }
body { margin: 0; overflow-wrap: break-word; }
p { margin: 0.7em 0; text-align: ALIGN; orphans: 2; widows: 2; }
a { color: inherit; text-decoration: none; }
p:has(+ .display), p:has(+ .codeblock), p:has(+ table) { break-after: avoid; }
h1, h2, h3, h4, h5, h6 { margin: 1.3em 0 0.5em; line-height: 1.3; break-after: avoid; break-inside: avoid; }
h1 { font-size: FIRST; } h2 { font-size: SECOND; } h3, h4, h5, h6 { font-size: 1rem; }
h3, h4, h5, h6 { padding: 0.1em 0.4em; margin-left: -0.4em; }
body > :first-child, .callout > :first-child { margin-top: 0; }
img { break-inside: avoid; }
.display { text-align: center; margin: 0.9em 0; break-inside: avoid; }
.display img { max-width: 100%; max-height: 200mm; object-fit: contain; vertical-align: middle; }
.caption { text-align: center; margin: -0.5em 0 1em; break-before: avoid; }
.code { padding: 0.05em 0.2em; border-radius: 2px; }
pre { font: inherit; font-size: 0.9rem; line-height: 1.45; white-space: pre-wrap; margin: 0; }
.typed { margin: 0.9em 0; }
.codeblock { margin: 0.9em 0; padding: 0.5em 0.9em 0.7em; background: CODE; break-inside: avoid;
  -webkit-box-decoration-break: clone; box-decoration-break: clone; }
.codeblock .label { font-size: 0.8rem; margin-bottom: 0.3em; break-after: avoid; }
.output { margin: -0.5em 0 0.9em; padding: 0 0.9em; border-left: 0.75pt solid; }
.output .label { font-size: 0.8rem; margin-bottom: 0.2em; break-after: avoid; }
.callout { display: flow-root; margin: 1em 0; padding: 0.6em 1em; border-left: 3pt solid; box-decoration-break: clone;
  -webkit-box-decoration-break: clone; }
.callout > :last-child { margin-bottom: 0; }
.callout.followed { margin-bottom: 0; } .callout.joined { margin-top: 0; }
.head { font-weight: bold; line-height: 1.4; margin-bottom: 0.5em; break-after: avoid; display: flow-root; }
.tag { padding: 0.05em 0.35em; } .name { text-decoration: underline; text-underline-offset: 0.15em; }
.number { float: right; font-size: 1rem; font-weight: normal; }
.equation { position: relative; break-inside: avoid; } .equation .display { padding: 0 4em; }
.equation .number { position: absolute; float: none; right: 0; top: 50%; transform: translateY(-50%); }
.end { float: right; margin-left: 1em; } .ending { margin: 0; height: 1.5em; }
.boxed { width: fit-content; border: 0.75pt solid; padding: 0.4em 0.9em; margin: 0.9em 0; break-inside: avoid; }
.banner { text-align: center; color: TITLE; font-weight: bold; line-height: 1.35; margin: 0.6rem 0; break-inside: avoid; }
.banner .boxed { margin: 0 auto; } .banner .banner { margin: 0; }
.item { position: relative; padding-left: 2em; margin: 0.25em 0; }
.item > p { margin: 0; } .item > .mark { position: absolute; left: 0; } .item > .bullet { font-size: 0.75em; top: 0.25em; left: 0.4em; }
.item > .mark:has(.box) { font-size: 1em; top: 0; }
.box { display: inline-block; width: 0.8em; height: 0.8em; line-height: 0.8em; border: 0.75pt solid; text-align: center;
  vertical-align: -0.1em; font-weight: bold; }
.quote { border-left: 2pt solid; padding-left: 0.9em; margin: 0.7em 0; } .quote .quote { margin: 0; }
hr { border: 0; border-top: 0.75pt solid; margin: 1.4em 0; }
table { border-collapse: collapse; margin: 0.9em 0; } table.center { margin-left: auto; margin-right: auto; } tr { break-inside: avoid; }
th, td { border: 0.75pt solid BORDER; padding: 0.25em 0.7em; vertical-align: top; }
.rule { width: 8em; border-top: 0.75pt solid DIM; margin: 2em 0 0.7em; break-after: avoid; }
.footnote { font-size: 0.9rem; margin: 0.25em 0; padding-left: 2em; } .footnote .mark { display: inline-block; width: 2em; margin-left: -2em; }
.source { padding-left: 3em; } .source .mark { width: 3em; margin-left: -3em; }
]]

-- The list of sources at the end (citations.lua).
function Page:sources()
  local out = { #self.cited > 0 and not self.ruled and '<div class="rule"></div>' or "" }
  for n, source in ipairs(self.cited) do
    local shown = require("notedown.citations").describe(source)
    local text = self:words(shown.text, { color = "NotedownFootnote" })
    if shown.url then text = ('<a href="%s">%s</a>'):format(escape(shown.url), text) end
    out[#out + 1] = ('<div class="footnote source" id="c%d" style="%s"><span class="mark">[%d]</span>%s</div>'):format(n,
      css({ "NotedownFootnote" }), n, text)
  end
  return table.concat(out, "\n")
end

-- Reads the note for M.html, which doesn't need the buffer anymore.
function M.read(buf, gray)
  local page = setmetatable({ buf = buf, scan = require("notedown.blocks").scan(buf), gray = gray, marks = {}, raw = {},
    blocks = {}, tables = {}, definitions = {}, items = {}, inline = {}, gone = {}, rest = {},
    title = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(buf), ":t:r") }, Page)
  page:read()
  return page
end

-- The page's HTML in the current theme. asset(source, color) returns { path, width,
-- height }, { problem }, or nil if it isn't known yet.
function M.html(page, asset)
  page.asset, page.ruled = asset, nil
  local body = page:flow(0, #page.scan.lines - 1, {})
  body = body .. page:sources()
  local function color(name, what) return hex(highlights.get(name)[what or "fg"]) end
  local sizes = require("notedown.config").get("heading_sizes")
  local bg, font = highlights.page(), require("notedown.images.font").get()
  local colors = {
    BG = hex(bg),
    FG = color("Normal") or (highlights.is_light(bg) and "#000000" or "#ffffff"),
    DIM = color("NotedownDash") or "gray",
    BORDER = color("NotedownTableBorder") or "gray",
    TITLE = color("NotedownTitle"),
    ALIGN = require("notedown.config").get("justify") and "justify" or "left",
    FIRST = sizes[1] .. "rem",
    SECOND = sizes[2] .. "rem",
    CODE = color("NotedownCode", "bg") or "transparent",
    FONT = (font and '"' .. font.family .. '", ' or "") .. "monospace",
  }
  return ("<!doctype html>\n<html><head><meta charset=\"utf-8\"><title>%s</title>\n<style>\n%s</style></head>\n<body>\n%s\n</body></html>\n")
    :format(escape(page.title), (STYLE:gsub("%f[%w]%u%u+%f[%W]", colors)), body)
end

-- What's on it ------------------------------------------------------------------

-- Changes the colors in an SVG from pdftocairo: `ink`, the default color of formulas
-- and drawings, becomes `to`. With `gray`, other colors become grays, and with `flip`,
-- light and dark are also swapped, for colors chosen on the opposite kind of page.
-- (convert.lua already makes drawings for the page they're on.)
function M.recolored(svg, ink, to, gray, flip)
  return (svg:gsub("rgb%(([%d.]+)%%, ([%d.]+)%%, ([%d.]+)%%%)", function(r, g, b)
    r, g, b = tonumber(r) * 2.55, tonumber(g) * 2.55, tonumber(b) * 2.55
    local function near(color, shift, value) return math.abs(bit.band(bit.rshift(color, shift), 0xff) - value) < 1.5 end
    if near(ink, 16, r) and near(ink, 8, g) and near(ink, 0, b) then return hex(to) end
    if not gray then return nil end
    local light = 0.299 * r + 0.587 * g + 0.114 * b
    light = math.floor((flip and 255 - light or light) + 0.5)
    return ("rgb(%d,%d,%d)"):format(light, light, light)
  end))
end

local function read(path)
  local file = assert(io.open(path, "rb"))
  local data = file:read("*a")
  file:close()
  return data
end

local function write(path, data)
  local file = assert(io.open(path, "wb"))
  file:write(data)
  file:close()
end

local function png_size(path)
  local data = read(path)
  local function number(at)
    local a, b, c, d = data:byte(at, at + 3)
    return ((a * 256 + b) * 256 + c) * 256 + d
  end
  return number(17), number(21)
end

-- Makes the image for a source, in a coroutine. Returns { svg, width, height } in
-- points, { path, width, height } in CSS pixels, or { problem }.
local function make(source, base, gray, flip, in_theme)
  local run = convert.run
  local function picture(path, scale, negate)
    if gray then
      local command = { "magick", path, "-colorspace", "Gray", path }
      if negate then command = { "magick", path, "-colorspace", "Gray", "-channel", "RGB", "-negate", path } end
      local ok = run(command)
      if not ok then return { problem = "" } end
    end
    local width, height = png_size(path)
    return { path = path, width = width / scale, height = height / scale }
  end
  if source.kind == "video" then
    if not vim.uv.fs_stat(source.path) then return { problem = "no file " .. source.path } end
    -- Use a video's first frame, or one from the middle if that's blank, as in many
    -- animations.
    local out = base .. ".png"
    local function frame(at)
      return run({ "ffmpeg", "-v", "error", "-y", "-ss", at, "-i", source.path, "-frames:v", "1", out })
    end
    local ok, _, errors, why = frame("0")
    if not ok or not vim.uv.fs_stat(out) then return { problem = why or errors } end
    local _, spread = run({ "magick", out, "-format", "%[fx:standard_deviation]", "info:" })
    if (tonumber(spread) or 1) < 0.01 then
      local _, length = run({ "ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", source.path })
      if tonumber(length) then frame(("%.2f"):format(tonumber(length) / 2)) end
    end
    -- A dark picture would use a lot of ink.
    local _, light = run({ "magick", out, "-format", "%[fx:mean]", "info:" })
    return picture(out, 1, (tonumber(light) or 1) < 0.25)
  elseif source.kind == "picture" then
    local path, _, start = convert.png(source, 80)
    if start then
      local co = coroutine.running()
      start(vim.schedule_wrap(function(ok, problem) coroutine.resume(co, ok, problem) end))
      local ok, problem = coroutine.yield()
      if not ok then return { problem = problem or "can't show it" } end
    end
    vim.uv.fs_copyfile(path, base .. ".png")
    return picture(base .. ".png", 1)
  end
  local original, problem = convert.original(source, in_theme)
  if not original then return { problem = problem or "can't make it" } end
  if source.kind == "mermaid" then
    vim.uv.fs_copyfile(original, base .. ".png")
    return picture(base .. ".png", convert.DIAGRAM, flip)
  end
  local ok, _, errors, why = run({ "pdftocairo", "-svg", original, base .. ".svg" })
  if not ok then return { problem = why or errors } end
  local svg = read(base .. ".svg")
  local width, height = svg:match('width="([%d.]+)[pt]*" height="([%d.]+)')
  width, height = tonumber(width), tonumber(height)
  if source.kind ~= "inline" then
    -- Crop it to what's drawn, including anything white.
    local _, _, box = run({ "gs", "-q", "-dBATCH", "-dNOPAUSE", "-sDEVICE=bbox", "-c",
      "<</WhiteIsOpaque true>> setpagedevice", "-f", original })
    local x1, y1, x2, y2 = (box or ""):match("%%%%HiResBoundingBox: ([%d.-]+) ([%d.-]+) ([%d.-]+) ([%d.-]+)")
    if x1 and tonumber(x2) > tonumber(x1) then
      local x, y = tonumber(x1) - 0.5, height - tonumber(y2) - 0.5
      width, height = tonumber(x2) - x + 0.5, tonumber(y2) - tonumber(y1) + 1
      svg = svg:gsub('width="[^"]*" height="[^"]*" viewBox="[^"]*"',
        ('width="%.3f" height="%.3f" viewBox="%.3f %.3f %.3f %.3f"'):format(width, height, x, y, width, height), 1)
    end
  end
  return { svg = svg, width = width, height = height }
end
M.make = make -- for export_markdown.lua

-- Saves the note as a PDF at `path`, in the Print theme, or in the current one if
-- `print` is nil. Calls done(problem, count): the problem is nil if it worked, and
-- count is how many images couldn't be made and show as typed.
function M.save(buf, path, print, done)
  local missing = M.missing()
  if missing then return done(missing) end
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  local function finish(problem, wrong)
    vim.fn.delete(dir, "rf")
    done(problem, wrong)
  end
  local ink, page = highlights.get("NotedownMath").fg or 0xffffff, highlights.page()
  local gray, flip = false, false
  local function in_theme(fn)
    if not print then return fn() end
    return highlights.with(print, fn)
  end
  if print then
    gray = print.gray == true
    flip = in_theme(function() return highlights.is_light(highlights.page()) end) ~= highlights.is_light(page)
  end

  local made, wanted, variants = {}, {}, {}
  local function key(source) return table.concat({ source.kind, source.text or "", source.path or "" }, "\n") end
  -- Read the note only once, since it may be edited while the images are made.
  local page = in_theme(function() return M.read(buf, gray) end)
  in_theme(function()
    M.html(page, function(source)
      if not made[key(source)] then
        made[key(source)] = {}
        wanted[#wanted + 1] = source
      end
    end)
  end)

  local function finished()
    local wrong, files = 0, 0
    for _, source in ipairs(wanted) do
      if made[key(source)].problem then wrong = wrong + 1 end
    end
    local ok, text = pcall(in_theme, function()
      return M.html(page, function(source, group)
        local asset = made[key(source)]
        if not asset.svg then return asset end
        local to = highlights.get(group or "NotedownMath").fg or 0
        local name = key(source) .. "\n" .. to
        if not variants[name] then
          files = files + 1
          variants[name] = { path = ("%s/v%d.svg"):format(dir, files), width = asset.width, height = asset.height }
          write(variants[name].path, source.kind == "tikz" and M.recolored(asset.svg, to, to, gray, false)
            or M.recolored(asset.svg, ink, to, gray, flip))
        end
        return variants[name]
      end)
    end)
    if not ok then return finish(tostring(text)) end
    write(dir .. "/note.html", text)
    coroutine.wrap(function()
      -- Use a separate profile, since the user's may be open.
      local printed, _, errors, why = convert.run({ M.browser(), "--headless", "--disable-gpu", "--no-first-run",
        "--user-data-dir=" .. dir .. "/profile", "--no-pdf-header-footer", "--generate-pdf-document-outline",
        "--print-to-pdf=" .. dir .. "/note.pdf", require("notedown.uri").from_fname(dir .. "/note.html") })
      if not printed or not vim.uv.fs_stat(dir .. "/note.pdf") then
        return finish(why or "Chrome couldn't print it: " .. (vim.trim(errors):match("[^\n]*$") or ""))
      end
      local copied, problem = vim.uv.fs_copyfile(dir .. "/note.pdf", path)
      finish(not copied and "can't write " .. path .. ": " .. tostring(problem) or nil, wrong)
    end)()
  end

  local left = #wanted
  if left == 0 then return finished() end
  for i, source in ipairs(wanted) do
    coroutine.wrap(function()
      local ok, asset = pcall(make, source, dir .. "/a" .. i, gray, flip, in_theme)
      made[key(source)] = ok and asset or { problem = tostring(asset) }
      left = left - 1
      if left == 0 then finished() end
    end)()
  end
end

return M
