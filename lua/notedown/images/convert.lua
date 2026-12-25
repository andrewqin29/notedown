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
--
-- latex.lua typesets formulas and drawings, titles.lua draws headings and titles, and
-- programs.lua runs the programs that this needs.

local cache = require("notedown.images.cache")
local fonts = require("notedown.images.font")
local highlights = require("notedown.highlights")
local latex = require("notedown.images.latex")
local png = require("notedown.images.png")
local problems = require("notedown.images.problems")
local programs = require("notedown.images.programs")
local terminal = require("notedown.images.terminal")
local titles = require("notedown.images.titles")
local util = require("notedown.util")

local M = {}

-- The most rows a video can be tall, unless the note gives its width.
M.VIDEO_ROWS = 20
-- The most pixels tall that the frames of one over half as wide as the text are.
local LARGE_VIDEO = 720

-- Makes ImageMagick write an image's density unchanged, instead of converting its unit.
local KEEP_DENSITY = { "-set", "units", "PixelsPerCentimeter" }

-- Settings for mermaid's style.
local MERMAID = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/mermaid/"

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
local kinds = { heading = titles.heading, banner = titles.banner, title = titles.title }

-- Draws ImageMagick's arguments `drawn`, no larger than `most` (columns, rows),
-- centered on whole cells, with the density that shows it in its real size.
local function on_cells(drawn, most, out)
  local cell = terminal.cell()
  local limit = most and { "-resize", ("%dx%d>"):format(most[1] * cell.width, most[2] * cell.height) } or {}
  return programs.magick(drawn, limit, "-background", "none", "-gravity", "center", "-extent",
    ("%%[fx:ceil(w/%d)*%d]x%%[fx:ceil(h/%d)*%d]"):format(cell.width, cell.width, cell.height, cell.height),
    "-units", "PixelsPerCentimeter", "-density", tostring(96 * cell.scale), out)
end

-- What an image made by on_cells depends on, besides its content.
local function cells_key(most)
  local cell = terminal.cell()
  return table.concat({ cell.width, cell.height, cell.scale, most and most[1] or "", most and most[2] or "" }, " ")
end

-- A formula or drawing, cropped to its content.
local function page(most, document, typeset_pdf)
  return document .. "\n4 " .. cells_key(most), function(out, base)
    local pdf, problem = typeset_pdf(base)
    if not pdf then return false, problem end
    return on_cells({ "-density", ("%.2f"):format(96 * terminal.cell().scale), pdf .. "[0]", "-trim", "+repage" }, most, out)
  end, document
end

function kinds.latex(source, _, most) return page(most, latex.typeset("", source.text, source.text)) end

function kinds.inline(source)
  local cell = terminal.cell()
  local document, make = latex.line_math(source.text, cell.height, cell.width, source.color)
  return ("%d %d 5\n%s"):format(cell.width, cell.height, document), make, document
end

function kinds.tikz(source, _, most) return page(most, latex.drawing(source.text)) end

-- Mermaid's settings. The file has white on black, which we change to the color of math
-- on the page's color, with the grays in between.
local mermaid_config
local function mermaid_colors()
  local ink, paper = highlights.get("NotedownMath").fg or 0xffffff, highlights.page()
  local config = mermaid_config:gsub("#(%x%x)%x%x%x%x", function(gray)
    return ("#%06x"):format(highlights.blend(ink, paper, tonumber(gray, 16) / 255))
  end)
  local font = fonts.get()
  if font then config = config:gsub('("fontFamily": ")[^"]*"', function(start) return start .. font.family .. ', monospace"' end) end
  return (config:gsub('"darkMode": true', '"darkMode": ' .. tostring(not highlights.is_light(paper))))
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
      util.write_file(base .. ".mmd", source.text)
      util.write_file(base .. ".json", config)
      -- Without a path, mermaid-cli looks for a browser that puppeteer has downloaded.
      util.write_file(base .. ".browser.json", vim.json.encode({ executablePath = require("notedown.browser").find(), args = { "--headless=new" } }))
      local ok, printed, errors = programs.run({ "mmdc", "-i", base .. ".mmd", "-o", base .. ".drawn.png", "-b", "transparent",
        "-s", tostring(DIAGRAM), "-p", base .. ".browser.json", "-c", base .. ".json" })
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
    local cell, width, height = terminal.cell(), png.size(drawn)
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
    local ok, _, errors = programs.run({ "ffmpeg", "-v", "error", "-y", "-i", source.path, "-frames:v", "1",
      "-vf", filter, "-c:v", "png", out })
    return ok, problems.ffmpeg(errors)
  end
end

local UNREADABLE = "can't read it as a picture"
local VECTOR = { svg = true, eps = true, ai = true }

function kinds.picture(source)
  local path = source.path
  local url, data = path:find("^%w%w+://") ~= nil, path:match("^data:image/[%w+.-]+;base64,(.+)$")
  local key = path
  if not url and not data then key = version(path) end
  return key, function(out, base)
    local input = path
    if url then
      input = base .. ".data"
      if not programs.run({ "curl", "-fsSL", "-o", input, path }) then return false, "couldn't download it" end
    elseif data then
      input = base .. ".data"
      local ok, decoded = pcall(vim.base64.decode, data)
      if not ok then return false, UNREADABLE end
      util.write_file(input, decoded)
    elseif not vim.uv.fs_stat(path) then
      return false, problems.no_file(path)
    end
    local ext = path:match("%.(%w+)$")
    ext = ext and ext:lower()
    if ext == "pdf" then
      return programs.magick("-density", "192", input .. "[0]", "-background", "white", "-alpha", "remove", "-trim",
        KEEP_DENSITY, out), UNREADABLE
    elseif VECTOR[ext] then
      return programs.magick("-background", "none", "-density", "192", input .. "[0]", KEEP_DENSITY, out), UNREADABLE
    end
    return programs.magick(input .. "[0]", "-scale", "1920x1080>", KEEP_DENSITY, out), UNREADABLE
  end
end

-- For export.lua: the PDF of a formula or drawing, or the PNG of a diagram (M.DIAGRAM
-- times its size), or nil and the problem. Call it from a coroutine. Drawings use the
-- colors that are set inside within(fn).
M.DIAGRAM = DIAGRAM
function M.original(source, within)
  local what, get
  if source.kind == "mermaid" then
    what, get = diagram(source)
  elseif source.kind == "inline" then
    what, get = latex.in_line(source.text, source.color)
  elseif source.kind == "tikz" then
    within(function() what, get = latex.drawing(source.text) end)
  else
    what, get = latex.typeset("", source.text, source.text)
  end
  vim.fn.mkdir(cache.DIR, "p")
  local base = ("%s/%s-%s-%d"):format(cache.DIR, source.kind, vim.fn.sha256("export " .. what):sub(1, 24), vim.fn.getpid())
  local path, problem = get(base)
  programs.clean(base)
  return path, programs.stopped() or problem
end

-- The PNG for a source (find.lua), in a window with `columns` for text, no larger than
-- `most` { columns, rows }. Returns its path, a key for its content, and if it isn't
-- made yet, make(done), which calls done with whether it worked and why not. The last
-- value is what it shows, if an image in another size can stand in for it.
function M.png(source, columns, most)
  local depends, make, what = kinds[source.kind](source, columns, most)
  what = what and source.kind .. "\n" .. what
  if source.kind == "picture" and png.is_png(source.path) then return source.path, depends end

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
      ok = ok and png.is_png(out) and vim.uv.fs_rename(out, path)
      programs.clean(work)
      if ok then cache.clean_soon() end
      done(ok == true, programs.stopped() or problem)
    end)()
  end, what
end

return M
