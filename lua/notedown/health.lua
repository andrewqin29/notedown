-- :checkhealth notedown. Lists which optional programs are missing. Notes don't
-- complain about them: whatever can't be drawn just shows as typed.

local M = {}

local PROGRAMS = {
  { "magick", "headings, formulas and pictures (ImageMagick 7)" },
  { "fc-match", "headings (fontconfig)" },
  { "pdflatex", "formulas and TikZ drawings" },
  { "gs", "formulas and TikZ drawings (Ghostscript, for ImageMagick to read PDFs)" },
  { "mmdc", "diagrams (mermaid-cli)" },
  { "ffmpeg", "videos" },
  { "pdftocairo", ":export (poppler)" },
  { "curl", "pictures on the web" },
}

-- Makes a small image as notes do, and returns what went wrong, if anything. A program can be
-- installed without all that it needs, such as LaTeX's packages.
local function try(source)
  local convert, cache = require("notedown.images.convert"), require("notedown.images.cache")
  local dir, done, problem = cache.DIR, nil, nil
  -- In a folder of its own, since otherwise one from before could be there.
  cache.DIR = vim.fn.tempname()
  local ok, err = pcall(function()
    local _, _, make = convert.png(source, 40, { 40, 10 })
    make(function(made, why) done, problem = made and "made" or "failed", why end)
    vim.wait(40000, function() return done ~= nil end, 20)
  end)
  vim.fn.delete(cache.DIR, "rf")
  cache.DIR = dir
  if done == "made" then return nil end
  return problem or not ok and err or "ImageMagick can't make the picture"
end

local function has(...)
  return vim.iter({ ... }):all(function(name) return vim.fn.executable(name) == 1 end)
end

-- Draws one of each kind whose programs are there.
local function drawings()
  local advice = {
    ["ImageMagick can't make the picture"] = { "Install Ghostscript", "ImageMagick's policy.xml may forbid reading PDFs: allow it there" },
  }
  local function report(what, source)
    local problem = try(source)
    if not problem then return vim.health.ok(what .. " can be drawn") end
    local file = problem:match("LaTeX has no file (%S+)")
    vim.health.error(("%s can't be drawn: %s"):format(what, problem),
      file and ("Install the TeX package with " .. file .. ", such as from texlive-latex-extra") or advice[problem])
  end
  if has("magick", "pdflatex", "gs") then
    report("a formula", { kind = "inline", text = "\\frac{a}{b} \\in \\mathbb{R}" })
    report("a TikZ drawing", { kind = "tikz", text = "\\begin{tikzcd} A \\arrow[r] & B \\end{tikzcd}" })
  end
  if has("mmdc") then report("a mermaid diagram", { kind = "mermaid", text = "graph LR; A-->B" }) end
end

function M.check()
  require("notedown").load()
  local health = vim.health
  health.start("notedown")
  for _, lang in ipairs({ "markdown", "markdown_inline" }) do
    if vim.treesitter.language.add(lang) then
      health.ok(lang .. " parser")
    else
      health.error("no " .. lang .. " parser", "Install it with nvim-treesitter")
    end
  end

  local config = require("notedown.config")
  local problems = config.problems()
  for _, problem in ipairs(problems) do health.error("notedown.lua: " .. problem, ":config opens it") end
  if #problems == 0 then health.ok("settings: " .. vim.fn.fnamemodify(config.file(), ":~")) end

  health.start("notedown: images")
  if require("notedown.images.terminal").supported() then
    health.ok("the terminal shows images")
  else
    local why = require("notedown.images.terminal").why() or { "the terminal can't show images", "Use Ghostty or kitty" }
    health.warn(why[1] .. ": they show as typed", why[2])
  end
  if not vim.o.termguicolors then health.warn("'termguicolors' is off, and images need it") end
  for _, program in ipairs(PROGRAMS) do
    local name, use = unpack(program)
    if vim.fn.executable(name) == 1 then
      health.ok(name .. ": " .. use)
    elseif name == "magick" and vim.fn.executable("convert") == 1 then
      health.warn("ImageMagick is version 6, without the program magick: needed for " .. use, "Install version 7")
    else
      health.warn(name .. " isn't installed: needed for " .. use)
    end
  end
  drawings()
  if require("notedown.paste").supported() then
    health.ok("the clipboard: :paste")
  else
    health.warn("the clipboard can't be read: needed for :paste", "Install wl-clipboard, or xclip on X11")
  end
  local font = require("notedown.images.font").get()
  if font then health.info("headings are drawn in " .. font.family) end
  local browser = require("notedown.export").browser()
  if browser then
    health.ok(vim.fs.basename(browser) .. ": diagrams and :export")
  else
    health.warn("no Google Chrome or Chromium: needed for diagrams and :export")
  end
  local can, cannot = require("notedown.run").languages()
  health.start("notedown: running code")
  health.ok("can be run: " .. table.concat(can, ", "))
  if #cannot > 0 then health.info("need their programs installed: " .. table.concat(cannot, ", ")) end
  health.start("notedown: files")
  local cache = require("notedown.images.cache")
  health.info(("made images are kept in %s, up to %d MB"):format(cache.DIR, cache.LIMIT / 1024 / 1024))
end

return M
