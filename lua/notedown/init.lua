-- notedown: a note format for Neovim, built on markdown and rendered in the
-- buffer. Its parts:
--
--   render          drawing each note, and showing the line under
--                   the cursor as typed
--   markdown        headings, lists, checkboxes, quotes, ---, ==highlights==
--   blocks          >> note / tip / important / warning / caution, >> python
--                   and code in any language, >> latex, >> tikz, >> mermaid, >> boxed
--   theorems        >> theorem / lemma / definition / proof ..., numbered
--   justify         justified paragraphs, lines broken for the whole paragraph
--   typography      dashes, curly quotes, fractions, © ® ™
--   footnotes       [^label] numbered, and the section of them kept up to date
--   links           Enter opens the link under the cursor
--   images          typeset math, diagrams, pictures, and # and ## drawn
--                   larger, in terminals that show images
--   queries         the notes' language, a copy of markdown: syntax
--                   the format replaces does nothing; *bold* and _italic_
--   lists           Enter, Tab and Shift-Tab while writing a list
--   complete        >> tags in blink.cmp's popup
--   highlights      every color, from the colorscheme or a theme
--   themes          :theme, colors for notes only; themes/ has them
--   run             Shift-Enter runs a code block, its output put under it
--   locked          keeps outputs as the code printed them
--   folds           proofs, examples and outputs folded with Enter
--   breadcrumb      the heading path at the top of notes' windows
--   toc             :toc, a table of contents popup
--   help            :help or F1, what to write and the commands
--   reading         :read, reading mode, and :raw, raw reading mode
--   indent          indenting code in >> blocks as it's typed
--   scroll          scrolling a row at a time in reading mode
--   export          :export, the note as a PDF; export_box asks where to
--   width           :setwidth, a fixed width for notes

local M = {}

local done = false

-- What each note gets besides rendering.
local function note(buf)
  -- How far in wrapped lines continue (blocks.lua, list_pattern).
  vim.bo[buf].formatlistpat = require("notedown.blocks").list_pattern
  require("notedown.footnotes").attach(buf)
  require("notedown.links").attach(buf)
  require("notedown.lists").attach(buf)
  require("notedown.run").attach(buf)
  require("notedown.locked").attach(buf)
  require("notedown.complete").setup()
  vim.keymap.set("n", "<F1>", function() require("notedown.help").open() end, { buffer = buf, desc = "notedown help" })
end

-- Lowercase commands for notes: nvim only allows commands of your own that
-- start with a capital, so :read, :raw, :toc, :export, :help and :h typed on their own
-- are turned into :Read, :Raw, :Toc, :Export and :Help when you press Enter, and
-- :setwidth (with or without a number) into :Setwidth, and :theme or :themes
-- (with or without a name) into :Theme. With anything after
-- them the others are nvim's own: :read file puts its text below the cursor,
-- :help topic opens nvim's help.
local LOWERCASE = { read = "Read", raw = "Raw", toc = "Toc", help = "Help", h = "Help", export = "Export" }

local function lowercase()
  local line = vim.fn.getcmdtype() == ":" and vim.fn.getcmdline() or ""
  local command = LOWERCASE[line]
  local width = line:match("^setwidth%s*(%d*)$")
  if width then command = vim.trim("Setwidth " .. width) end
  local theme = line:match("^themes?$") and "" or line:match("^themes?%s+(%S*)%s*$")
  if theme then command = vim.trim("Theme " .. theme) end
  if command and (vim.bo.filetype == "notedown" or require("notedown.reading").active()) then
    return "<C-u>" .. command .. "<CR>"
  end
  -- (Ctrl-]: an abbreviation is put in full first, which a mapping's keys don't do)
  return vim.fn.wildmenumode() == 1 and "<CR>" or "<C-]><CR>"
end

local function attach(buf)
  if not require("notedown.render").attach(buf) then return end
  -- snacks.nvim, if its images are on, leaves the buffer's to notedown.
  vim.b[buf].snacks_image_attached = true
  note(buf)
end

-- Called once, at startup (plugin/notedown.lua): before any note
-- opens, since it's what makes .nd files notes.
function M.setup()
  if done then return end
  done = true

  vim.filetype.add({ extension = { nd = "notedown" } })
  require("notedown.queries").setup()
  require("notedown.highlights").setup()
  require("notedown.images").setup()
  require("notedown.render").setup()
  require("notedown.breadcrumb").setup()
  require("notedown.reading").setup()
  require("notedown.width").setup()
  require("notedown.folds").setup()
  require("notedown.run").setup()
  require("notedown.themes").setup()

  vim.api.nvim_create_autocmd("FileType", {
    group = vim.api.nvim_create_augroup("notedown", { clear = true }),
    pattern = "notedown",
    callback = function(ev) attach(ev.buf) end,
  })
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) then attach(buf) end
  end

  -- Notes have markdown's icon.
  local ok, devicons = pcall(require, "nvim-web-devicons")
  if ok then
    devicons.set_icon({ nd = devicons.get_icons().md })
    devicons.set_icon_by_filetype({ notedown = "nd" })
  end

  vim.api.nvim_create_user_command("Toc", function() require("notedown.toc").open() end,
    { desc = "Table of contents of the note" })
  vim.api.nvim_create_user_command("Notedown", function() require("notedown.render").toggle() end,
    { desc = "Toggle rendering notes" })
  vim.api.nvim_create_user_command("Export", function() require("notedown.export_box").open() end,
    { desc = "Save the note as a PDF" })
  vim.api.nvim_create_user_command("Help", function() require("notedown.help").open() end,
    { desc = "notedown's help" })
  vim.keymap.set("c", "<CR>", lowercase, { expr = true, desc = "Bare :read, :toc and :help in notes" })
end

return M
