-- Draws headings, title blocks and the first lines of theorems with ImageMagick, for
-- convert.lua. It explains what these functions return.

local fonts = require("notedown.images.font")
local highlights = require("notedown.highlights")
local latex = require("notedown.images.latex")
local png = require("notedown.images.png")
local programs = require("notedown.images.programs")
local terminal = require("notedown.images.terminal")

local M = {}

-- The least rows a heading takes.
local HEADING_ROWS = 2
-- How far an underline is below the baseline, relative to the size of the text.
local UNDERLINE = 0.1

-- Measures a font: { width, baseline }, the width of its characters and how far the
-- baseline is below the top of the text, relative to its size. nil if ImageMagick can't
-- read it. We get the size of normal text from the width of the terminal's cells.
local measured = {}
local function measure(file)
  if not measured[file] then
    -- Twice as many characters add their exact width. %@ is the box around the ink, and
    -- an H stands on the baseline.
    local size, count = 200, 10
    local ok, sizes = programs.run({ "magick", "-background", "none", "-font", file, "-pointsize", tostring(size),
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
    local ok, formats = programs.run({ "magick", "-list", "format" })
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
    local ok, all = programs.run({ "fc-query", "-f", "%{charset}\n", file })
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

-- How headings and titles are drawn:
--
--   font, color, size  ImageMagick's font and color, and the size in pixels
--   glyph              the width of its characters in pixels
--   room               the most pixels that a line can be wide
--   math               the highlight group for the color of math
--   base               the start of the names for temporary files
--   files              a list that the names of those are added to
--   each               optional, arguments to draw on every line, such as an underline
--   tag                optional, { arguments, width } of what goes before the first line
--   align              where lines go, by default "west" (left)

-- ImageMagick's arguments for that font, color and size.
local function style_of(how)
  return { "-background", "none", "-fill", how.color, "-font", how.font, "-pointsize", tostring(how.size), "-gravity", "center" }
end

-- Splits a text into words and math, each { text or file, width, space }. `space` is whether
-- there's a space before it. Returns nil if the math can't be typeset.
local function words_of(text, spans, height, how)
  local words = {}
  local function add_text(from, to)
    for space, word in text:sub(from, to):gmatch("(%s*)(%S*)") do
      if word ~= "" or space ~= "" then
        words[#words + 1] = { text = word, width = vim.api.nvim_strwidth(unstyled(word)) * how.glyph, space = space ~= "" }
      end
    end
  end
  local at = 1
  for i, span in ipairs(spans) do
    add_text(at, span[1] - 1)
    local file = how.base .. "-" .. i
    how.files[#how.files + 1] = file
    local _, make = latex.line_math(span[3], height, nil, how.math)
    if not make(file .. ".part.png", file) then return nil end
    words[#words + 1] = { file = file .. ".part.png", width = (png.size(file .. ".part.png")) }
    at = span[2] + 1
  end
  add_text(at, #text)
  return words
end

-- Groups words that have no space in between, since a line can't break there. Each group is a
-- list of words, with their `width`.
local function joined(words)
  local parts = {}
  for _, word in ipairs(words) do
    if #parts == 0 or word.space then parts[#parts + 1] = { width = 0 } end
    local part = parts[#parts]
    if word.file or word.text ~= "" then table.insert(part, word) end
    part.width = part.width + word.width
  end
  return parts
end

-- Lays out text and its math (`spans`, from pieces.lua) in lines no wider than the room.
-- Returns ImageMagick's arguments, the number of lines and their height, or nil if the math
-- can't be typeset.
local function lay_out(text, spans, how)
  local ok, height = programs.run(vim.list_extend({ "magick", unpack(style_of(how)) }, { "label:X", "-format", "%h", "info:" }))
  height = ok and tonumber(height)
  if not height then return nil end
  -- Without Pango we can't draw styles, or characters the font doesn't have.
  local plain = not has_pango()
  if plain and not covers(how.font, unstyled(text)) then return nil end
  local words = words_of(text, spans, height, how)
  if not words then return nil end

  local glyph, tag = how.glyph, how.tag
  local out, line, used, count = {}, nil, 0, 0
  local function finish()
    if line and count == 0 and tag then
      vim.list_extend(out, vim.list_extend({ "(" }, tag[1]))
      if #line > 0 then
        vim.list_extend(out, vim.list_extend(vim.list_extend({ "(" }, line), { "+append", unpack(how.each or {}) }))
        out[#out + 1] = ")"
      end
      vim.list_extend(out, { "+append", ")" })
      count = 1
    elseif line then
      vim.list_extend(out, vim.list_extend(vim.list_extend({ "(" }, line), { "+append", unpack(how.each or {}) }))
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
    elseif plain or not shown:find("\2") and next(on) == nil and covers(how.font, shown) then
      vim.list_extend(line, label(unstyled(shown)))
    else
      -- Cut it to the height of a label, since other fonts can be taller.
      vim.list_extend(line, { "(", "-fill", how.color })
      vim.list_extend(line, read_text("pango", markup(shown, on, how.size)))
      vim.list_extend(line, { "-gravity", "northwest", "-extent", "%[fx:w]x" .. height, "-gravity", "center", ")" })
    end
    typed = ""
  end
  for _, part in ipairs(joined(words)) do
    if line and used + glyph + part.width <= how.room then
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
  return vim.list_extend(out, { "-gravity", how.align or "west", "-append" }), count, height
end

-- The same with the math in the text. If it can't be typeset, it shows as typed.
local function lay_out_all(text, how)
  local drawn, count, height = lay_out(text, require("notedown.pieces").math(text), how)
  if not drawn then drawn, count, height = lay_out(text, {}, how) end
  return drawn, count, height
end

-- A heading that is wider than the window wraps, instead of getting smaller.
function M.heading(source, columns)
  local cell = terminal.cell()
  local scale = require("notedown.config").get("heading_sizes")[source.level]
  local color = "#" .. highlights.hex("NotedownH" .. source.level)
  local high = source.text:find("\2h", 1, true) and vim.inspect(highlights.get("NotedownHighlight")) or ""
  local key = table.concat({ source.text, scale, color, columns, cell.width, cell.height, font_key(), latex.STRUT, high, 6 }, "\n")
  return key, function(out, base)
    local font, glyph = heading_font()
    if not font then return false end
    local size = math.floor(cell.width / glyph.width * scale + 0.5)
    -- Fill whole cells exactly, with the density that shows it in its real size.
    local width = ("%%[fx:ceil(ceil(w/%f)*%f)]"):format(cell.width, cell.width)
    local height = ("%%[fx:floor(max(%d,ceil(h/%f))*%f)]"):format(HEADING_ROWS, cell.height, cell.height)
    local files = {}
    local how = { font = font, color = color, size = size, glyph = size * glyph.width, room = (columns - 1) * cell.width,
      math = "NotedownH" .. source.level, base = base, files = files }
    local drawn = lay_out_all(source.text, how)
    local ok = drawn and programs.magick(style_of(how), drawn, "-gravity", "west", "-extent", width .. "x" .. height,
      "-units", "PixelsPerCentimeter", "-density", tostring(96 * cell.scale), out)
    for _, file in ipairs(files) do programs.clean(file) end
    return ok or false
  end, table.concat({ source.level, color, source.text, high }, "\n")
end

-- ImageMagick's arguments to draw a title block (find.lua): its lines, centered, and
-- its subtitles the same way.
local function banner(source, font, glyph, color, room, base, files)
  local size = math.floor(terminal.cell().width / glyph.width * source.scale * require("notedown.config").get("title_size") + 0.5)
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
      local how = { font = font, color = color, size = size, glyph = size * glyph.width, room = room,
        math = "NotedownTitle", base = name, files = files, align = "center" }
      drawn = lay_out_all(part, how)
      -- Set the style again, since a subtitle before it changes it.
      drawn = drawn and vim.list_extend(vim.list_extend({ "(" }, style_of(how)), vim.list_extend(drawn, { ")" }))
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

function M.banner(source, columns)
  local cell = terminal.cell()
  local color = "#" .. highlights.hex("NotedownTitle")
  local key = table.concat({ source.id, require("notedown.config").get("title_size"), color, columns, cell.width, cell.height, cell.scale,
    font_key(), latex.STRUT }, "\n")
  return key, function(out, base)
    local font, glyph = heading_font()
    if not font then return false end
    local files = {}
    local drawn = banner(source, font, glyph, color, columns * cell.width, base, files)
    local ok = drawn and programs.magick({ "-background", "none" }, drawn, "-gravity", "center", "-extent",
      ("%%[fx:ceil(ceil(w/%f)*%f)]x%%[fx:floor(ceil(h/%f)*%f)]"):format(cell.width, cell.width, cell.height, cell.height),
      "-units", "PixelsPerCentimeter", "-density", tostring(96 * cell.scale), out)
    for _, file in ipairs(files) do programs.clean(file) end
    return ok or false
  end, source.id .. "\n" .. color
end

function M.title(source, columns)
  local cell = terminal.cell()
  local color = "#" .. highlights.hex(source.color)
  local width = math.max(1, columns - source.bars)
  -- This group is reversed, so its text color is the background.
  local tag_colors = highlights.get("NotedownTheoremTag")
  local back, ink = ("#%06X"):format(tag_colors.fg), ("#%06X"):format(tag_colors.bg)
  local key = table.concat({ source.tag, source.text, source.number, source.size, color, back, ink, width, cell.width, cell.height, cell.scale,
    font_key(), latex.STRUT, 4 }, "\n")
  return key, function(out, base)
    local font, glyph = heading_font()
    local text_font = font and fonts.get().regular
    local text_glyph = font and measure(text_font)
    if not text_glyph then return false end
    local text_size = cell.width / text_glyph.width
    local size = math.floor(cell.width / glyph.width * source.size + 0.5)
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
    local how = { font = font, color = color, size = size, glyph = size * glyph.width, room = room,
      math = source.color, base = base, files = files, each = line, tag = tag }
    local drawn, count, line_height = lay_out_all(source.text, how)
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
      ok = programs.magick(style_of(how), drawn, "-gravity", "west", "-extent", math.ceil(width * cell.width - 0.001) .. "x" .. height, "+repage", number,
        "-units", "PixelsPerCentimeter", "-density", tostring(96 * cell.scale), out)
    end
    for _, file in ipairs(files) do programs.clean(file) end
    return ok
  end, table.concat({ source.tag, source.text, source.number, source.size, color, back, ink }, "\n")
end

return M
