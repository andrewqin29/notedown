-- Makes the PNG files that notes show:
--
--   latex    formulas, with pdflatex
--   inline   math in a line of text, also with pdflatex, one row tall
--   tikz     drawings, with pdflatex and TikZ
--   mermaid  diagrams, with mermaid-cli (mmdc) and the settings in mermaid/
--   heading  # and ## headings, with ImageMagick, since a terminal has only one text size.
--            Bold, in the terminal's font.
--   banner   >> title blocks: larger, centered, with their subtitles and box
--   title    a theorem's first line: its name on a background, the rest underlined, and its
--            number on the right
--   video    a video's first frame, with ffmpeg (video.lua plays it)
--   picture  a file or URL. PNGs are used as they are, others go through ImageMagick.
--
-- Files are kept (cache.lua) and named by a hash of everything they depend on. A PNG's
-- density says how large to show it (store.lua).

local cache = require("notedown.images.cache")
local fonts = require("notedown.images.font")
local highlights = require("notedown.highlights")
local problems = require("notedown.images.problems")
local sandbox = require("notedown.images.sandbox")
local terminal = require("notedown.images.terminal")

local M = {}

-- The most rows a video can be tall, unless the note gives its width.
M.VIDEO_ROWS = 20
-- The most pixels tall that the frames of one over half as wide as the text are.
local LARGE_VIDEO = 720

-- How many programs can run at once, and how long each may take (ms).
local AT_ONCE, TIMEOUT = math.max(3, math.min(6, math.floor(vim.uv.available_parallelism() / 2))), 30000

-- The least rows a heading takes.
local HEADING_ROWS = 2
-- How far an underline is below the baseline, relative to the size of the text.
local UNDERLINE = 0.1

-- Makes ImageMagick write an image's density unchanged, instead of converting its unit.
local KEEP_DENSITY = { "-set", "units", "PixelsPerCentimeter" }

-- Settings for mermaid's style, and for the browser it uses.
local MERMAID = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/mermaid/"

-- Programs ---------------------------------------------------------------

-- `continued` has the next steps of images that are already being made. They go before those
-- in `queue`, so that the first images of a note don't wait for a step of all the others.
local running, queue, continued = 0, {}, {}
local resumed -- the coroutine that a finished program has just continued

local function start_next()
  while running < AT_ONCE and (#continued > 0 or #queue > 0) do
    running = running + 1
    table.remove(#continued > 0 and continued or queue, 1)()
  end
end

-- Runs a program and waits for it. Call it from a coroutine. Returns whether it
-- succeeded, its output and its errors. If the program isn't installed or takes too
-- long, `stopped` has the reason, by coroutine.
local stopped = setmetatable({}, { __mode = "k" })
-- Keep LaTeX from breaking lines in its log.
local ENV = { max_print_line = "1000", error_line = "254", half_error_line = "238" }

local function run(command, cwd)
  local co = coroutine.running()
  local function done(result)
    running = running - 1
    if result.missing then
      stopped[co] = "needs " .. command[1] .. ", which isn't installed"
    elseif result.code == 124 then
      stopped[co] = ("%s took longer than %d seconds"):format(command[1], TIMEOUT / 1000)
    end
    resumed = co
    local ok, err = coroutine.resume(co, result.code == 0, result.stdout or "", result.stderr or "")
    resumed = nil
    start_next()
    assert(ok, err)
  end
  local list = co == resumed and continued or queue
  list[#list + 1] = function()
    local ok = pcall(vim.system, command, { cwd = cwd, timeout = TIMEOUT, env = ENV }, vim.schedule_wrap(done))
    if not ok then vim.schedule(function() done({ code = -1, missing = true }) end) end -- not installed
  end
  vim.schedule(start_next)
  return coroutine.yield()
end

local function magick(...)
  return (run(vim.iter({ "magick", ... }):flatten():totable()))
end

local function write(path, content)
  local file = assert(io.open(path, "wb"))
  file:write(content)
  file:close()
end

-- Kinds of image ---------------------------------------------------------

-- A function for each kind of image. It gets a source (find.lua) and returns:
--
--   1. a string with everything the image depends on
--   2. make(out, base), which writes the PNG to `out` and returns whether it could, and if
--      not, why. It runs in a coroutine. `base` is the start of the names for its temporary
--      files.
--   3. a string for what the image shows, regardless of text size. While a new size is made,
--      an older image with the same string can be shown (store.lua).
--
-- Images are made in the exact size they're shown, on whole cells, because scaling by
-- the terminal blurs them and loses thin lines. So each text size needs new images. The
-- slow parts, LaTeX's PDFs and the diagrams, are kept and used for every size.
local kinds = {}

local function hex(group)
  local color = highlights.get(group).fg
  return ("%06X"):format(color or 0xffffff)
end

local LATEX = [[
\documentclass[preview,border=0pt,varwidth%s,12pt]{standalone}
\usepackage{amscd, amsfonts, amsmath, amssymb, mathtools, xcolor}
%s\begin{document}
{ \normalsize \selectfont
  \color[HTML]{%s}
%s}
\end{document}
]]

-- LaTeX's page width, and the most it can be widened by, in points.
local PAGE, MOST_OVER = 390, 5000

-- Only loaded for drawings, since it takes as long as typesetting a formula.
local TIKZ = [[
\usepackage{tikz}
\usetikzlibrary{arrows.meta, automata, backgrounds, calc, cd, decorations.markings, decorations.pathmorphing,
  decorations.pathreplacing, fit, intersections, matrix, patterns, positioning, shapes.geometric}
]]

-- Swaps the colors of a drawing made for a dark page when the page is light: black
-- becomes the page's color, white the text's, and grays are reversed. We assume it was
-- made for a dark page if it fills with black or dark gray, or if it writes in white
-- without any colored fills.
local GRAYS = { darkgray = true, black = true, gray = true, lightgray = true, white = true, none = true }
function M.turned(text)
  local page = highlights.page()
  if not highlights.is_light(page) then return "" end
  local dark, colored = text:find("fill%W+darkgray") or text:find("fill%s*=%s*black") or text:find("double%s*=%s*black"), false
  for fill in text:gmatch("fill%s*=%s*(%a+)") do colored = colored or not GRAYS[fill] end
  local white = text:gsub("fill%s*=%s*white", ""):find("%f[%a]white%f[%A]")
  if not (dark or white and not colored) then return "" end
  local ink = highlights.get("NotedownMath").fg or 0
  local lines = {}
  for name, amount in vim.spairs({ black = 0, darkgray = 0.25, lightgray = 0.75, white = 1 }) do
    lines[#lines + 1] = ("\\definecolor{%s}{HTML}{%06X}\n"):format(name, highlights.blend(ink, page, amount))
  end
  return table.concat(lines)
end

-- Draws ImageMagick's arguments `drawn`, no larger than `most` (columns, rows),
-- centered on whole cells, with the density that shows it in its real size.
local function on_cells(drawn, most, out)
  local cell = terminal.cell()
  local limit = most and { "-resize", ("%dx%d>"):format(most[1] * cell.width, most[2] * cell.height) } or {}
  return magick(drawn, limit, "-background", "none", "-gravity", "center", "-extent",
    ("%%[fx:ceil(w/%d)*%d]x%%[fx:ceil(h/%d)*%d]"):format(cell.width, cell.width, cell.height, cell.height),
    "-units", "PixelsPerCentimeter", "-density", tostring(96 * cell.scale), out)
end

-- What an image made by on_cells depends on, besides its content.
local function cells_key(most)
  local cell = terminal.cell()
  return table.concat({ cell.width, cell.height, cell.scale, most and most[1] or "", most and most[2] or "" }, " ")
end

-- Why a PDF couldn't be made, by its path, so that it isn't tried again for each size.
local wrong = {}

-- Typesets `text` in a highlight group's color (by default, that of formulas). Returns
-- the document, and a function that returns the path of its PDF, or nil and the
-- problem. `source` is the part the user wrote. If there's an error, we show nothing,
-- since LaTeX would skip the wrong part and the result could look right.
local function typeset(packages, text, source, color)
  local ink = hex(color or "NotedownMath") -- get the color now, since the theme can change before it's typeset
  local function document(width) return LATEX:format(width, packages, ink, text) end
  return document(""), function(base)
    local pdf = cache.DIR .. "/pdf-" .. vim.fn.sha256(document("")):sub(1, 24) .. ".pdf"
    if vim.uv.fs_stat(pdf) then
      cache.used(pdf)
      return pdf
    elseif wrong[pdf] then
      return nil, wrong[pdf]
    end
    -- In an empty folder of its own, since LaTeX can write files where it runs.
    local folder = base .. ".tex"
    vim.fn.mkdir(folder, "p")
    local function finish(...)
      vim.fn.delete(folder, "rf")
      return ...
    end
    local command = sandbox.latex({ "pdflatex", "-interaction=nonstopmode", "-no-shell-escape", "main.tex" }, folder)
    write(folder .. "/main.tex", document(""))
    local ok = run(command, folder)
    -- Anything wider than the page would be cut off, so typeset it again on a wider
    -- page.
    local log = vim.fn.filereadable(folder .. "/main.log") == 1 and vim.fn.readfile(folder .. "/main.log") or {}
    if not ok then
      local problem = problems.latex(table.concat(log, "\n"), source)
      if not stopped[coroutine.running()] then wrong[pdf] = problem end
      return finish(nil, problem)
    end
    local over = 0
    for _, line in ipairs(log) do
      over = math.max(over, tonumber(line:match("^Overfull \\hbox %(([%d.]+)pt too wide%)")) or 0)
    end
    if over > 1 then
      write(folder .. "/main.tex", document(("=%dpt"):format(PAGE + math.min(over, MOST_OVER) + 10)))
      ok = run(command, folder)
    end
    if not ok or vim.fn.getfsize(folder .. "/main.pdf") <= 0 then return finish(nil, "there's nothing in it to show") end
    return finish(vim.uv.fs_rename(folder .. "/main.pdf", pdf) and pdf)
  end
end

-- A formula or drawing, cropped to its content.
local function page(packages, source, most)
  local document, typeset_pdf = typeset(packages, source.text, source.text)
  return document .. "\n4 " .. cells_key(most), function(out, base)
    local pdf, problem = typeset_pdf(base)
    if not pdf then return false, problem end
    return on_cells({ "-density", ("%.2f"):format(96 * terminal.cell().scale), pdf .. "[0]", "-trim", "+repage" }, most, out)
  end, document
end

function kinds.latex(source, _, most) return page("", source, most) end

-- Inline math is as large as the text and on the same baseline. A row of the terminal
-- is LINE points in LaTeX's 12pt font, with DEPTH of them below the baseline. This
-- makes capitals as tall as the terminal font's. Math that is taller than a row is
-- shrunk to fit.
local LINE, DEPTH = 15.3, 3.3
local STRUT = ("\\rule[-%.1fpt]{0pt}{%.1fpt}"):format(DEPTH, LINE)

-- Also used by export.lua, which shows the PDF itself.
M.LINE, M.DEPTH = LINE, DEPTH

-- Typesets inline math in a line of that height.
local function in_line(tex, color) return typeset("", "\\hbox{" .. STRUT .. "$" .. tex .. "$}", tex, color) end

-- A PNG's width and height in pixels.
local function png_size(path)
  local file = assert(io.open(path, "rb"))
  local data = file:read(24)
  file:close()
  local function number(at)
    local a, b, c, d = data:byte(at, at + 3)
    return ((a * 256 + b) * 256 + c) * 256 + d
  end
  return number(17), number(21)
end

-- Tall math is drawn this many times larger, then shrunk.
local LARGER = 8

-- Makes inline math for a row of `height` pixels. If `width` is given, the image is
-- padded to a multiple of it (the width of a cell).
local function line_math(tex, height, width, color)
  local document, typeset_pdf = in_line(tex, color)
  return document, function(out, base)
    local pdf, problem = typeset_pdf(base)
    if not pdf then return false, problem end
    local density = height * 72.27 / LINE
    if not width then
      return magick("-density", ("%.2f"):format(density), "-background", "none", pdf .. "[0]",
        "-resize", "x" .. height .. ">", "-gravity", "center", "-extent", "%wx" .. height, out)
    end
    local cells = ("%%[fx:ceil(w/%d)*%d]x"):format(width, width)
    local ok = magick("-density", ("%.2f"):format(density), "-background", "none", pdf .. "[0]",
      "-gravity", "center", "-extent", cells .. ("%%[fx:max(h,%d)]"):format(height), out)
    if not ok or select(2, png_size(out)) <= height then return ok end
    -- It's too tall for the row. Shrinking this image would blur it, so start from a
    -- much larger one. Trim it first, since only the space around it may be too tall.
    -- Then strengthen the thin lines and remove the faint halo that leaves.
    return magick("-density", ("%.2f"):format(density * LARGER), "-background", "none", pdf .. "[0]", "-trim", "+repage",
      "-filter", "Box", "-resize", ("x%%[fx:min(max(1,round(h/%d)),%d)]"):format(LARGER, height),
      "-channel", "A", "-unsharp", "0x0.7+0.8+0", "-level", "8%,88%", "-gamma", "1.15", "+channel",
      "-gravity", "center", "-extent", cells .. height, out)
  end
end

function kinds.inline(source)
  local cell = terminal.cell()
  local document, make = line_math(source.text, cell.height, cell.width, source.color)
  return ("%d %d 5\n%s"):format(cell.width, cell.height, document), make, document
end

function kinds.tikz(source, _, most) return page(TIKZ .. M.turned(source.text), source, most) end

-- Mermaid's settings. The file has white on black, which we change to the color of math
-- on the page's color, with the grays in between.
local mermaid_config
local function mermaid_colors()
  local ink, page = highlights.get("NotedownMath").fg or 0xffffff, highlights.page()
  local config = mermaid_config:gsub("#(%x%x)%x%x%x%x", function(gray)
    return ("#%06x"):format(highlights.blend(ink, page, tonumber(gray, 16) / 255))
  end)
  local font = fonts.get()
  if font then config = config:gsub('("fontFamily": ")[^"]*"', function(start) return start .. font.family .. ', monospace"' end) end
  return (config:gsub('"darkMode": true', '"darkMode": ' .. tostring(not highlights.is_light(page))))
end

-- Diagrams are drawn this many times larger, then shrunk.
local DIAGRAM = 3

-- Draws a diagram on a transparent page. Returns what it depends on, and a function
-- that makes it.
local function diagram(source)
  mermaid_config = mermaid_config or table.concat(vim.fn.readfile(MERMAID .. "config.json"), "\n")
  local config = mermaid_colors()
  local what = config .. "\n" .. source.text
  return what, function(base)
    local drawn = cache.DIR .. "/diagram-" .. vim.fn.sha256(what):sub(1, 24) .. ".png"
    if vim.uv.fs_stat(drawn) then
      cache.used(drawn)
    else
      write(base .. ".mmd", source.text)
      write(base .. ".json", config)
      local ok, printed, errors = run({ "mmdc", "-i", base .. ".mmd", "-o", base .. ".drawn.png", "-b", "transparent",
        "-s", tostring(DIAGRAM), "-p", MERMAID .. "puppeteer.json", "-c", base .. ".json" })
      ok = ok and vim.uv.fs_rename(base .. ".drawn.png", drawn)
      if not ok then return nil, problems.mermaid(errors .. "\n" .. printed, source.text) end
    end
    return drawn
  end
end

function kinds.mermaid(source, _, most)
  local what, draw = diagram(source)
  return what .. "\n4 " .. cells_key(most), function(out, base)
    local drawn, problem = draw(base)
    if not drawn then return false, problem end
    -- Show it a third larger, so that its text is about as large as the note's.
    local cell, width, height = terminal.cell(), png_size(drawn)
    local scale = cell.scale / DIAGRAM * 4 / 3
    if most then scale = math.min(scale, most[1] * cell.width / width, most[2] * cell.height / height) end
    return on_cells({ drawn, "-resize", ("%dx%d!"):format(math.max(1, math.floor(width * scale)), math.max(1, math.floor(height * scale))) },
      nil, out)
  end, what
end

-- Wraps text into lines of at most `width` columns.
function M.wrap(text, width)
  local lines, line = {}, ""
  for word in text:gmatch("%S+") do
    if line ~= "" and vim.api.nvim_strwidth(line .. " " .. word) > width then
      lines[#lines + 1] = line
      line = word
    else
      line = line == "" and word or line .. " " .. word
    end
  end
  lines[#lines + 1] = line
  return lines
end

-- Measures a font: { width, baseline }, the width of its characters and how far the
-- baseline is below the top of the text, relative to its size. nil if ImageMagick can't
-- read it. We get the size of normal text from the width of the terminal's cells.
local measured = {}
local function measure(file)
  if not measured[file] then
    -- Twice as many characters add their exact width. %@ is the box around the ink, and
    -- an H stands on the baseline.
    local size, count = 200, 10
    local ok, sizes = run({ "magick", "-background", "none", "-font", file, "-pointsize", tostring(size),
      "label:" .. ("H"):rep(count), "label:" .. ("H"):rep(2 * count), "-format", "%w %@\n", "info:" })
    local one, height, top, two = sizes:match("^(%d+) %d+x(%d+)%+%d+%+(%d+)\n(%d+) ")
    if not ok or not one or tonumber(two) <= tonumber(one) then return nil end
    measured[file] = { width = (two - one) / count / size, baseline = (height + top) / size }
  end
  return measured[file]
end

-- What an image with text depends on, for its font.
local function font_key() return (fonts.get() or { bold = "" }).bold end

-- The font for headings (font.lua) and its measures, or nil if there's none.
local function heading_font()
  local font = fonts.get()
  local bold = font and measure(font.bold)
  if bold then return font.bold, bold end
end

-- ImageMagick's arguments to draw text, either with "label" or with "pango", which
-- supports styles and takes missing characters from other fonts. We pass the text as a
-- setting because %, @ and [2] can have a special meaning in a file name.
local function read_text(by, text) return { "-define", "notedown:text=" .. text, by .. ":%[notedown:text]" } end
local function label(text) return read_text("label", text) end

-- Whether ImageMagick was built with Pango.
local pango
local function has_pango()
  if pango == nil then
    local ok, formats = run({ "magick", "-list", "format" })
    pango = ok and formats:find("PANGO", 1, true) ~= nil
  end
  return pango
end

-- Whether a font has every character of a text.
local charsets = {}
local function covers(file, text)
  if not text:find("[\128-\255]") then return true end
  if not charsets[file] then
    local ranges = {}
    local ok, all = run({ "fc-query", "-f", "%{charset}\n", file })
    for from, to in (ok and all or "0-10ffff"):gmatch("(%x+)%-?(%x*)") do
      ranges[#ranges + 1] = { tonumber(from, 16), tonumber(to ~= "" and to or from, 16) }
    end
    charsets[file] = ranges
  end
  for _, char in ipairs(vim.fn.split(text, [[\zs]])) do
    local code, found = vim.fn.char2nr(char), false
    for _, range in ipairs(charsets[file]) do found = found or code >= range[1] and code <= range[2] end
    if not found then return false end
  end
  return true
end

-- A heading's text without its style markers (headings.lua).
local function unstyled(text) return (text:gsub("\2%a", ""):gsub("\3", "$")) end

-- Converts text with style markers to Pango's markup. `on` has the styles active at its
-- start, and is updated to those at its end. `size` is in pixels.
local function markup(text, on, size)
  local high = highlights.get("NotedownHighlight")
  local fg, bg = high.fg, high.bg
  if high.reverse then fg, bg = bg or highlights.page(), fg end
  local out = {}
  for toggle, part in ("\2 " .. text):gmatch("\2(.)([^\2]*)") do
    if toggle ~= " " then on[toggle] = not on[toggle] or nil end
    if part ~= "" then
      local style = (on.i and ' font_style="italic"' or "") .. (on.s and ' strikethrough="true"' or "")
        .. (on.u and ' underline="single"' or "")
        .. (on.h and fg and (' foreground="#%06x"'):format(fg) or "") .. (on.h and bg and (' background="#%06x"'):format(bg) or "")
      out[#out + 1] = ("<span%s>%s</span>"):format(style,
        part:gsub("\3", "$"):gsub("[&<>]", { ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;" }))
    end
  end
  return ('<span font_desc="%s Bold %dpx">%s</span>'):format(fonts.get().family:gsub("[&<>\"]", ""), size, table.concat(out))
end

-- ImageMagick's arguments for text in a font, color and size. drawn_with keeps those
-- values for with_math.
local drawn_with = setmetatable({}, { __mode = "k" })
local function text_style(font, color, size)
  local style = { "-background", "none", "-fill", color, "-font", font, "-pointsize", tostring(size), "-gravity", "center" }
  drawn_with[style] = { font = font, color = color, size = size }
  return style
end

-- Lays out a heading's text and math in lines no wider than `room`. Returns
-- ImageMagick's arguments, the number of lines and their height, or nil if the math
-- can't be typeset.
--
--   style  from text_style
--   each   arguments to draw on every line, such as an underline
--   tag    { arguments, width } of what goes before the first line
--   align  where lines go, by default "west" (left)
local function with_math(text, spans, style, glyph, room, color, base, files, each, tag, align)
  local ok, height = run(vim.list_extend({ "magick", unpack(style) }, { "label:X", "-format", "%h", "info:" }))
  height = ok and tonumber(height)
  if not height then return nil end
  -- Without Pango we can't draw styles, or characters the font doesn't have.
  local with = drawn_with[style]
  local plain = not has_pango()
  if plain and not covers(with.font, unstyled(text)) then return nil end
  -- Each is { text or file, width, space }; space is whether there's one before it.
  local words = {}
  local function add_text(from, to)
    for space, word in text:sub(from, to):gmatch("(%s*)(%S*)") do
      if word ~= "" or space ~= "" then
        words[#words + 1] = { text = word, width = vim.api.nvim_strwidth(unstyled(word)) * glyph, space = space ~= "" }
      end
    end
  end
  local at = 1
  for i, span in ipairs(spans) do
    add_text(at, span[1] - 1)
    local file = base .. "-" .. i
    files[#files + 1] = file
    local _, make = line_math(span[3], height, nil, color)
    if not make(file .. ".part.png", file) then return nil end
    words[#words + 1] = { file = file .. ".part.png", width = (png_size(file .. ".part.png")) }
    at = span[2] + 1
  end
  add_text(at, #text)

  -- Group words that have no space in between, since a line can't break there.
  local parts = {}
  for _, word in ipairs(words) do
    if #parts == 0 or word.space then parts[#parts + 1] = { width = 0 } end
    local part = parts[#parts]
    if word.file or word.text ~= "" then table.insert(part, word) end
    part.width = part.width + word.width
  end
  local out, line, used, count = {}, nil, 0, 0
  local function finish()
    if line and count == 0 and tag then
      vim.list_extend(out, vim.list_extend({ "(" }, tag[1]))
      if #line > 0 then
        vim.list_extend(out, vim.list_extend(vim.list_extend({ "(" }, line), { "+append", unpack(each or {}) }))
        out[#out + 1] = ")"
      end
      vim.list_extend(out, { "+append", ")" })
      count = 1
    elseif line then
      vim.list_extend(out, vim.list_extend(vim.list_extend({ "(" }, line), { "+append", unpack(each or {}) }))
      out[#out + 1] = ")"
      count = count + 1
    end
  end
  if tag then line, used = {}, tag[2] end
  local typed, on = "", {}
  local function flush()
    -- label: drops spaces at the start, so add them as an empty image.
    local spaces = #typed:match("^ *")
    if spaces > 0 then
      vim.list_extend(line, { "-size", ("%dx%d"):format(math.floor(spaces * glyph + 0.5), height), "xc:none", "+size" })
    end
    local shown = typed:sub(spaces + 1)
    if shown == "" then
      -- nothing but spaces
    elseif plain or not shown:find("\2") and next(on) == nil and covers(with.font, shown) then
      vim.list_extend(line, label(unstyled(shown)))
    else
      -- Cut it to the height of a label, since other fonts can be taller.
      vim.list_extend(line, { "(", "-fill", with.color })
      vim.list_extend(line, read_text("pango", markup(shown, on, with.size)))
      vim.list_extend(line, { "-gravity", "northwest", "-extent", "%[fx:w]x" .. height, "-gravity", "center", ")" })
    end
    typed = ""
  end
  for _, part in ipairs(parts) do
    if line and used + glyph + part.width <= room then
      if #line > 0 or typed ~= "" then typed, used = typed .. " ", used + glyph end
    else
      if line then flush() end
      finish()
      line, used = {}, 0
    end
    for _, word in ipairs(part) do
      if word.file then
        flush()
        line[#line + 1] = word.file
      else
        typed = typed .. word.text
      end
    end
    used = used + part.width
  end
  if line then flush() end
  finish()
  return vim.list_extend(out, { "-gravity", align or "west", "-append" }), count, height
end

-- A heading that is wider than the window wraps, instead of getting smaller.
function kinds.heading(source, columns)
  local cell = terminal.cell()
  local scale = require("notedown.config").get("heading_sizes")[source.level]
  local color = "#" .. hex("NotedownH" .. source.level)
  local high = source.text:find("\2h", 1, true) and vim.inspect(highlights.get("NotedownHighlight")) or ""
  local key = table.concat({ source.text, scale, color, columns, cell.width, cell.height, font_key(), STRUT, high, 6 }, "\n")
  return key, function(out, base)
    local font, glyph = heading_font()
    if not font then return false end
    local size = math.floor(cell.width / glyph.width * scale + 0.5)
    -- Fill whole cells exactly, with the density that shows it in its real size.
    local width = ("%%[fx:ceil(ceil(w/%f)*%f)]"):format(cell.width, cell.width)
    local height = ("%%[fx:floor(max(%d,ceil(h/%f))*%f)]"):format(HEADING_ROWS, cell.height, cell.height)
    local style = text_style(font, color, size)
    local files = {}
    local function draw(spans)
      return with_math(source.text, spans, style, size * glyph.width, (columns - 1) * cell.width,
        "NotedownH" .. source.level, base, files)
    end
    -- If its math can't be typeset, show it as typed.
    local drawn = draw(require("notedown.pieces").math(source.text)) or draw({})
    local ok = drawn and magick(style, drawn, "-gravity", "west", "-extent", width .. "x" .. height,
      "-units", "PixelsPerCentimeter", "-density", tostring(96 * cell.scale), out)
    for _, file in ipairs(files) do M.clean(file) end
    return ok or false
  end, table.concat({ source.level, color, source.text, high }, "\n")
end

-- ImageMagick's arguments to draw a title block (find.lua): its lines, centered, and
-- its subtitles the same way.
local function banner(source, font, glyph, color, room, base, files)
  local size = math.floor(terminal.cell().width / glyph.width * source.scale * require("notedown.config").get("title_size") + 0.5)
  local style = text_style(font, color, size)
  -- The box: the thickness of its line, and the space beside and above the text.
  local line, beside, over = math.max(1, math.floor(size / 14 + 0.5)), math.floor(size * 0.8), math.floor(size * 0.2)
  if source.boxed then room = room - 2 * (line + beside) end
  local out = { "(" }
  for i, part in ipairs(source.parts) do
    local name = base .. "-" .. i
    local drawn
    if type(part) == "table" then
      drawn = banner(part, font, glyph, color, room, name, files)
    else
      local function draw(spans)
        return with_math(part, spans, style, size * glyph.width, room, "NotedownTitle", name, files, nil, nil, "center")
      end
      -- If its math can't be typeset, show it as typed.
      drawn = draw(require("notedown.pieces").math(part)) or draw({})
      -- Set the style again, since a subtitle before it changes it.
      drawn = drawn and vim.list_extend(vim.list_extend({ "(" }, style), vim.list_extend(drawn, { ")" }))
    end
    if not drawn then return nil end
    vim.list_extend(out, drawn)
  end
  vim.list_extend(out, { "-gravity", "center", "-append" })
  if source.boxed then
    -- Without Copy, the border's color would also fill the transparent parts.
    vim.list_extend(out, { "-compose", "Copy", "-bordercolor", "none", "-border", beside .. "x" .. over,
      "-bordercolor", color, "-border", tostring(line), "-compose", "Over" })
  end
  out[#out + 1] = ")"
  return out
end

function kinds.banner(source, columns)
  local cell = terminal.cell()
  local color = "#" .. hex("NotedownTitle")
  local key = table.concat({ source.id, require("notedown.config").get("title_size"), color, columns, cell.width, cell.height, cell.scale,
    font_key(), STRUT }, "\n")
  return key, function(out, base)
    local font, glyph = heading_font()
    if not font then return false end
    local files = {}
    local drawn = banner(source, font, glyph, color, columns * cell.width, base, files)
    local ok = drawn and magick({ "-background", "none" }, drawn, "-gravity", "center", "-extent",
      ("%%[fx:ceil(ceil(w/%f)*%f)]x%%[fx:floor(ceil(h/%f)*%f)]"):format(cell.width, cell.width, cell.height, cell.height),
      "-units", "PixelsPerCentimeter", "-density", tostring(96 * cell.scale), out)
    for _, file in ipairs(files) do M.clean(file) end
    return ok or false
  end, source.id .. "\n" .. color
end

function kinds.title(source, columns)
  local cell = terminal.cell()
  local color = "#" .. hex(source.color)
  local width = math.max(1, columns - source.bars)
  -- This group is reversed, so its text color is the background.
  local tag_colors = highlights.get("NotedownTheoremTag")
  local back, ink = ("#%06X"):format(tag_colors.fg), ("#%06X"):format(tag_colors.bg)
  local key = table.concat({ source.tag, source.text, source.number, source.size, color, back, ink, width, cell.width, cell.height, cell.scale,
    font_key(), STRUT, 4 }, "\n")
  return key, function(out, base)
    local font, glyph = heading_font()
    local text_font = font and fonts.get().regular
    local text_glyph = font and measure(text_font)
    if not text_glyph then return false end
    local text_size = cell.width / text_glyph.width
    local size = math.floor(cell.width / glyph.width * source.size + 0.5)
    local style = text_style(font, color, size)
    -- The underline is longer than any line, and gets cut off at the end.
    local under = math.floor(size * (glyph.baseline + UNDERLINE) + 0.5)
    local line = { "-draw", ("rectangle 0,%d 99999,%d"):format(under, under + math.max(1, math.floor(size / 16 + 0.5)) - 1) }
    local room = math.max(size, (width - 3 - #source.number) * cell.width)
    -- The theorem's name on its background, with space around it.
    local pad = math.floor(size * glyph.width / 2 + 0.5)
    local tag = { vim.iter({ "-background", back, "-fill", ink, label(source.tag),
      "-bordercolor", back, "-border", pad .. "x0", "-background", "none", "-fill", color,
      "-size", pad .. "x1", "xc:none", "+size" }):flatten():totable(), vim.api.nvim_strwidth(source.tag) * size * glyph.width + 3 * pad }
    local files = {}
    local function draw(spans)
      return with_math(source.text, spans, style, size * glyph.width, room, source.color, base, files, line, tag)
    end
    local drawn, count, line_height = draw(require("notedown.pieces").math(source.text))
    if not drawn then drawn, count, line_height = draw({}) end
    local ok = false
    if drawn then
      local rows = math.max(HEADING_ROWS, math.ceil(count * line_height / cell.height))
      local height = math.floor(rows * cell.height)
      local top = math.floor((height - count * line_height) / 2)
      local number = {}
      if source.number ~= "" then
        -- On the baseline of the first line, one column from the edge.
        number = vim.iter({ "(", "-font", text_font, "-pointsize", ("%.2f"):format(text_size), label(source.number), ")",
          "-gravity", "northeast", "-geometry",
          ("+%d+%d"):format(math.floor(cell.width), math.floor(top + glyph.baseline * size - text_glyph.baseline * text_size + 0.5)), "-composite" }):flatten():totable()
      end
      ok = magick(style, drawn, "-gravity", "west", "-extent", math.ceil(width * cell.width - 0.001) .. "x" .. height, "+repage", number,
        "-units", "PixelsPerCentimeter", "-density", tostring(96 * cell.scale), out)
    end
    for _, file in ipairs(files) do M.clean(file) end
    return ok
  end, table.concat({ source.tag, source.text, source.number, source.size, color, back, ink }, "\n")
end

-- Identifies a file's content, so that a changed file gives a new image.
local function version(path)
  local stat = vim.uv.fs_stat(path)
  return stat and table.concat({ path, stat.mtime.sec, stat.mtime.nsec, stat.size }, "\n") or path
end
M.version = version

-- Shrink it to about the height it's shown at, because every frame is sent in this size.
-- That doesn't depend on the window, or resizing it would start the video again.
function kinds.video(source)
  local height = math.floor(M.VIDEO_ROWS * terminal.cell().height + 0.5)
  if source.large then height = math.max(height, LARGE_VIDEO) end
  -- Remove the pixels' shape, since a PNG would store it as density.
  local filter = ("scale=-1:'min(ih,%d)',setsar=0"):format(height)
  return version(source.path) .. "\n" .. filter, function(out)
    if not vim.uv.fs_stat(source.path) then return false, problems.no_file(source.path) end
    local ok, _, errors = run({ "ffmpeg", "-v", "error", "-y", "-i", source.path, "-frames:v", "1",
      "-vf", filter, "-c:v", "png", out })
    return ok, problems.ffmpeg(errors)
  end
end

local UNREADABLE = "can't read it as a picture"
local VECTOR = { svg = true, eps = true, ai = true }
-- ImageMagick goes by the ending, and some of its formats are scripts that can read and write
-- files. So only these, or no ending, for which it goes by the content.
local PICTURES = { pdf = true }
for ext in ("png jpg jpeg jpe jfif gif webp avif heic heif jxl jp2 bmp tif tiff ico psd tga ppm pgm pbm pnm qoi"):gmatch("%S+") do
  PICTURES[ext] = true
end

-- For pictures on the web: only https, also after a redirect, and not too large.
local DOWNLOAD = { "curl", "-fsSL", "--proto", "=https", "--proto-redir", "=https", "--max-redirs", "5", "--max-time", "25",
  "--max-filesize", tostring(50 * 1024 * 1024) }

-- Why a picture on the web can't be downloaded, or nil. By default none are, since that tells its
-- server that you opened the note.
local function refused(url)
  local allowed = require("notedown.config").get("web_pictures")
  local host = url:match("^%w+://([^/?#]*)"):gsub("^.*@", ""):gsub(":%d*$", ""):lower()
  if type(allowed) == "table" then
    allowed = vim.iter(allowed):any(function(name) return host == name:lower() or vim.endswith(host, "." .. name:lower()) end)
  end
  if not allowed then return ("it's on %s: the setting web_pictures allows that"):format(host) end
  if not url:find("^https://") then return "only https addresses are downloaded" end
end

function kinds.picture(source)
  local path = source.path
  local url, data = path:find("^%w%w+://") ~= nil, path:match("^data:image/[%w+.-]+;base64,(.+)$")
  local key = path
  if not url and not data then key = version(path) end
  return key, function(out, base)
    local input = path
    if url then
      input = base .. ".data"
      local why = refused(path)
      if why then return false, why end
      if not run(vim.list_extend(vim.deepcopy(DOWNLOAD), { "-o", input, "--", path })) then
        return false, "couldn't download it"
      end
    elseif data then
      input = base .. ".data"
      local ok, decoded = pcall(vim.base64.decode, data)
      if not ok then return false, UNREADABLE end
      write(input, decoded)
    elseif not vim.uv.fs_stat(path) then
      return false, problems.no_file(path)
    end
    local ext = path:match("%.(%w+)$")
    ext = ext and not data and ext:lower()
    if ext and not url and not PICTURES[ext] and not VECTOR[ext] then return false, UNREADABLE end
    if ext == "pdf" then
      return magick("-density", "192", input .. "[0]", "-background", "white", "-alpha", "remove", "-trim",
        KEEP_DENSITY, out), UNREADABLE
    elseif VECTOR[ext] then
      return magick("-background", "none", "-density", "192", input .. "[0]", KEEP_DENSITY, out), UNREADABLE
    end
    return magick(input .. "[0]", "-scale", "1920x1080>", KEEP_DENSITY, out), UNREADABLE
  end
end

-- Files ------------------------------------------------------------------

-- For export.lua: the PDF of a formula or drawing, or the PNG of a diagram (M.DIAGRAM
-- times its size), or nil and the problem. Call it from a coroutine. Drawings use the
-- colors that are set inside within(fn).
M.DIAGRAM = DIAGRAM
function M.original(source, within)
  local what, get
  if source.kind == "mermaid" then
    what, get = diagram(source)
  elseif source.kind == "inline" then
    what, get = in_line(source.text, source.color)
  elseif source.kind == "tikz" then
    within(function() what, get = typeset(TIKZ .. M.turned(source.text), source.text, source.text) end)
  else
    what, get = typeset("", source.text, source.text)
  end
  vim.fn.mkdir(cache.DIR, "p")
  local base = ("%s/%s-%s-%d"):format(cache.DIR, source.kind, vim.fn.sha256("export " .. what):sub(1, 24), vim.fn.getpid())
  local path, problem = get(base)
  M.clean(base)
  return path, stopped[coroutine.running()] or problem
end

-- Runs a program from a coroutine, sharing the limit with those that make images.
-- Returns whether it succeeded, its output, its errors, and why it couldn't run, if so.
function M.run(command)
  local ok, output, errors = run(command)
  return ok, output, errors, stopped[coroutine.running()]
end

local function is_png(path)
  local file = io.open(path, "rb")
  local start = file and file:read(8)
  if file then file:close() end
  return start == "\137PNG\r\n\26\n"
end

-- Deletes the temporary files of an image.
function M.clean(base)
  for _, ext in ipairs({ ".mmd", ".json", ".data", ".drawn.png", ".part.png" }) do vim.uv.fs_unlink(base .. ext) end
end

-- The PNG for a source (find.lua), in a window with `columns` for text, no larger than
-- `most` { columns, rows }. Returns its path, a key for its content, and if it isn't
-- made yet, make(done), which calls done with whether it worked and why not. The last
-- value is what it shows, if an image in another size can stand in for it.
function M.png(source, columns, most)
  local depends, make, what = kinds[source.kind](source, columns, most)
  what = what and source.kind .. "\n" .. what
  if source.kind == "picture" and is_png(source.path) then return source.path, depends end

  local base = cache.DIR .. "/" .. source.kind .. "-" .. vim.fn.sha256(depends):sub(1, 24)
  local path = base .. ".png"
  if vim.uv.fs_stat(path) then return path, path, nil, what end
  return path, path, function(done)
    coroutine.wrap(function()
      vim.fn.mkdir(cache.DIR, "p")
      -- Write to a temporary file first, so that an unfinished image is never shown.
      -- Its name has our process id, since another Neovim may be making the same image.
      local work = base .. "-" .. vim.fn.getpid()
      local out = work .. ".part.png"
      local ok, problem = make(out, work)
      ok = ok and is_png(out) and vim.uv.fs_rename(out, path)
      M.clean(work)
      if ok then cache.clean_soon() end
      done(ok == true, stopped[coroutine.running()] or problem)
    end)()
  end, what
end

return M
