-- :checkhealth notedown. Lists which optional programs are missing. Notes don't
-- complain about them: whatever can't be drawn just shows as typed.

local M = {}

local PROGRAMS = {
  { "magick", "headings, formulas and pictures (ImageMagick)" },
  { "fc-match", "headings (fontconfig)" },
  { "pdflatex", "formulas and TikZ drawings" },
  { "gs", "formulas and TikZ drawings (Ghostscript, for ImageMagick to read PDFs)" },
  { "mmdc", "diagrams (mermaid-cli)" },
  { "ffmpeg", "videos" },
  { "pdftocairo", ":export (poppler)" },
  { "curl", "pictures on the web" },
}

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
    health.warn("the terminal doesn't show images: they show as typed", "Use Ghostty or kitty")
  end
  if not vim.o.termguicolors then health.warn("'termguicolors' is off, and images need it") end
  for _, program in ipairs(PROGRAMS) do
    local name, use = unpack(program)
    if vim.fn.executable(name) == 1 then
      health.ok(name .. ": " .. use)
    else
      health.warn(name .. " isn't installed: needed for " .. use)
    end
  end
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
