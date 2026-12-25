-- Typesets formulas and drawings with pdflatex.

local cache = require("notedown.images.cache")
local highlights = require("notedown.highlights")
local png = require("notedown.images.png")
local problems = require("notedown.images.problems")
local programs = require("notedown.images.programs")
local util = require("notedown.util")

local M = {}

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

-- Why a PDF couldn't be made, by its path, so that it isn't tried again for each size.
local wrong = {}

-- Typesets `text` in a highlight group's color (by default, that of formulas). Returns
-- the document, and a function that returns the path of its PDF, or nil and the
-- problem. `source` is the part the user wrote. If there's an error, we show nothing,
-- since LaTeX would skip the wrong part and the result could look right.
function M.typeset(packages, text, source, color)
  local ink = highlights.hex(color or "NotedownMath") -- get the color now, since the theme can change before it's typeset
  -- The user's own go last, since they can need those packages.
  local own = require("notedown.config").get("latex")
  local before = packages .. own .. "\n"
  local function document(width) return LATEX:format(width, before, ink, text) end
  return document(""), function(base)
    local pdf = cache.DIR .. "/pdf-" .. vim.fn.sha256(document("")):sub(1, 24) .. ".pdf"
    if vim.uv.fs_stat(pdf) then
      cache.used(pdf)
      return pdf
    elseif wrong[pdf] then
      return nil, wrong[pdf]
    end
    local command = { "pdflatex", "-interaction=nonstopmode", "-no-shell-escape", base .. ".tex" }
    util.write_file(base .. ".tex", document(""))
    local ok = programs.run(command, cache.DIR)
    -- Anything wider than the page would be cut off, so typeset it again on a wider
    -- page.
    local log = vim.fn.filereadable(base .. ".log") == 1 and vim.fn.readfile(base .. ".log") or {}
    if not ok then
      local _, lines = document(""):match("^(.-)\\begin{document}"):gsub("\n", "")
      local problem = problems.latex(table.concat(log, "\n"), source, { text = own, last = lines })
      if not programs.stopped() then wrong[pdf] = problem end
      return nil, problem
    end
    local over = 0
    for _, line in ipairs(log) do
      over = math.max(over, tonumber(line:match("^Overfull \\hbox %(([%d.]+)pt too wide%)")) or 0)
    end
    if over > 1 then
      util.write_file(base .. ".tex", document(("=%dpt"):format(PAGE + math.min(over, MOST_OVER) + 10)))
      ok = programs.run(command, cache.DIR)
    end
    if not ok or vim.fn.getfsize(base .. ".pdf") <= 0 then return nil, "there's nothing in it to show" end
    return vim.uv.fs_rename(base .. ".pdf", pdf) and pdf
  end
end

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
local function turned(text)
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

-- Typesets a drawing.
function M.drawing(text) return M.typeset(TIKZ .. turned(text), text, text) end

-- Inline math is as large as the text and on the same baseline. A row of the terminal
-- is LINE points in LaTeX's 12pt font, with DEPTH of them below the baseline. This
-- makes capitals as tall as the terminal font's. Math that is taller than a row is
-- shrunk to fit.
M.LINE, M.DEPTH = 15.3, 3.3 -- also used by export.lua, which shows the PDF itself
-- An empty box of that height.
M.STRUT = ("\\rule[-%.1fpt]{0pt}{%.1fpt}"):format(M.DEPTH, M.LINE)

-- Typesets inline math in a line of that height.
function M.in_line(tex, color) return M.typeset("", "\\hbox{" .. M.STRUT .. "$" .. tex .. "$}", tex, color) end

-- Tall math is drawn this many times larger, then shrunk.
local LARGER = 8

-- Makes inline math for a row of `height` pixels. If `width` is given, the image is
-- padded to a multiple of it (the width of a cell).
function M.line_math(tex, height, width, color)
  local document, typeset_pdf = M.in_line(tex, color)
  return document, function(out, base)
    local pdf, problem = typeset_pdf(base)
    if not pdf then return false, problem end
    local density = height * 72.27 / M.LINE
    if not width then
      return programs.magick("-density", ("%.2f"):format(density), "-background", "none", pdf .. "[0]",
        "-resize", "x" .. height .. ">", "-gravity", "center", "-extent", "%wx" .. height, out)
    end
    local cells = ("%%[fx:ceil(w/%d)*%d]x"):format(width, width)
    local ok = programs.magick("-density", ("%.2f"):format(density), "-background", "none", pdf .. "[0]",
      "-gravity", "center", "-extent", cells .. ("%%[fx:max(h,%d)]"):format(height), out)
    if not ok or select(2, png.size(out)) <= height then return ok end
    -- It's too tall for the row. Shrinking this image would blur it, so start from a
    -- much larger one. Trim it first, since only the space around it may be too tall.
    -- Then strengthen the thin lines and remove the faint halo that leaves.
    return programs.magick("-density", ("%.2f"):format(density * LARGER), "-background", "none", pdf .. "[0]", "-trim", "+repage",
      "-filter", "Box", "-resize", ("x%%[fx:min(max(1,round(h/%d)),%d)]"):format(LARGER, height),
      "-channel", "A", "-unsharp", "0x0.7+0.8+0", "-level", "8%,88%", "-gamma", "1.15", "+channel",
      "-gravity", "center", "-extent", cells .. height, out)
  end
end

return M
