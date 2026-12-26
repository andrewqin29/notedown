-- notedown: a note format for Neovim, built on markdown and rendered in the buffer.
--
-- What a note can contain:
--
--   markdown     headings, lists, checkboxes, quotes, lines, ==highlights==
--   blocks       >> blocks: callouts, code, math, diagrams, boxes
--   theorems     numbered theorems, definitions, proofs and so on
--   tables       | tables |, with borders and aligned columns
--   footnotes    [^label], numbered and collected at the end of the note
--   diagnostics  mistakes in the note, such as references to nothing
--   links        Enter opens the link under the cursor, K shows a theorem and what refers to it
--   index        the theorems of all notes in a project
--   images/      formulas, diagrams, pictures, videos and large headings (images/init.lua)
--   typography   dashes, curly quotes, fractions, © ® ™
--
-- How it's drawn:
--
--   render       puts everything in the buffer, and shows the cursor's line as typed
--   blocks       finds >> blocks
--   block_marks  draws them
--   code         the languages of code, and its colors
--   markdown     draws markdown
--   queries      the language notes are parsed as: markdown with changes
--   syntax_tree  the syntax trees of notes with indented blocks
--   inline       finds *emphasis*, `code` and links inside lines
--   headings     lists the headings
--   pieces       how a piece of text shows, for tables and paragraphs
--   paragraphs   paragraphs with math
--   justify      justified paragraphs
--   hidden       lines that are replaced by something shorter
--   highlights   every color, from the colorscheme or a theme
--   themes       :theme, colors for notes only
--   width        :setwidth, a fixed width for notes
--   breadcrumb   the current headings, at the top of the window
--
-- Writing and reading:
--
--   lists        Enter, Tab and Shift-Tab in lists
--   complete     suggests >> tags in blink.cmp
--   indent       indents code in >> blocks while it's typed
--   config       :config, all settings
--   autoindent   :autoindent, indents what's in >> blocks, also on each save
--   format       makes gq safe
--   paste        :paste, adds the picture on the clipboard
--   run          Shift-Enter runs a code block
--   plots        shows the pictures that code makes under its output
--   locked       protects the output of code from edits
--   folds        Enter folds proofs, examples, problems and outputs
--   reading      :read, reading mode, and :raw, which shows the note as typed
--   live         :live, a live preview beside the note as typed
--   scroll       smooth scrolling in reading mode
--   commands     :Notedown, and the short commands in notes
--   toc          :toc, a table of contents
--   export       :export, saves the note as a PDF, with the styles in export.css
--   export_box   the popup that asks where to save it
--   help         :help or F1
--   health       :checkhealth notedown
--
-- Shared by the others:
--
--   window       the windows that show a note, and how wide its text can be
--   popup        opens and closes popups
--   browser      finds a browser, for PDFs and mermaid diagrams
--   memo         remembers a function's results
--   util         small helpers
--   uri          file:// addresses in all versions of Neovim
--
-- Words that the code uses:
--
--   scan         what blocks.lua found in a note: its lines and >> blocks (M.scan there)
--   mark         one thing that's drawn, as an extmark (render.lua)
--   item         something that shows as an image, and where it is (images/find.lua). In
--                lists.lua, an item of a list.
--   source       what an image is made from (images/convert.lua)
--   piece        a part of a line with its colors and width (pieces.lua)

local M = {}

local done = false

-- Set up everything a note needs besides rendering.
local function note(buf)
  -- How far the wrapped lines of a list item are indented (see list_pattern in
  -- block_marks.lua).
  vim.bo[buf].formatlistpat = require("notedown.block_marks").list_pattern
  require("notedown.commands").attach(buf)
  require("notedown.links").attach(buf)
  require("notedown.run").attach(buf)
  -- The others change the text, which in a live preview only live.lua does.
  if not vim.b[buf].notedown_live then
    require("notedown.footnotes").attach(buf)
    require("notedown.lists").attach(buf)
    require("notedown.locked").attach(buf)
    -- After the ones above, which also change the note when it's saved.
    require("notedown.autoindent").attach(buf)
    require("notedown.complete").setup()
    require("notedown.diagnostics").attach(buf)
  end
  vim.keymap.set("n", "<F1>", function() require("notedown.help").open() end, { buffer = buf, desc = "notedown help" })
end

local function attach(buf)
  if not require("notedown.render").attach(buf) then return end
  -- Stop snacks.nvim from drawing the images too.
  vim.b[buf].snacks_image_attached = true
  note(buf)
end

-- Whether a mapping is one of ours, by where its function is or what it calls.
local function is_ours(map)
  local from = map.callback and debug.getinfo(map.callback, "S").source or ""
  return from:find("/notedown/[%w_/]+%.lua$") ~= nil or from:find("/ftplugin/notedown%.lua$") ~= nil
    or (map.rhs or ""):find("^<Cmd>lua require%('notedown%.") ~= nil
end

-- Undoes attach(), when a note's filetype changes. Otherwise footnotes.lua and the others that
-- change the text would go on doing it in a file that isn't a note.
local function detach(buf)
  local reading, live = require("notedown.reading"), require("notedown.live")
  local _, win = reading.command()
  if win and vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == buf then
    live.close()
    reading.leave()
  end
  for _, name in ipairs({ "footnotes", "lists", "locked", "autoindent", "indent" }) do
    pcall(vim.api.nvim_del_augroup_by_name, ("notedown.%s.%d"):format(name, buf))
  end
  require("notedown.locked").detach(buf)
  require("notedown.indent").detach(buf)
  require("notedown.run").detach(buf)
  require("notedown.commands").detach(buf)
  require("notedown.render").detach(buf)
  for _, mode in ipairs({ "n", "x", "i" }) do
    for _, map in ipairs(vim.api.nvim_buf_get_keymap(buf, mode)) do
      if is_ours(map) then pcall(vim.keymap.del, mode, map.lhs, { buffer = buf }) end
    end
  end
  for name, ns in pairs(vim.api.nvim_get_namespaces()) do
    if name:find("^notedown") then vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1) end
  end
  -- Unless the new filetype has started its own.
  local highlighter = vim.treesitter.highlighter.active[buf]
  if highlighter and highlighter.tree:lang() == "notedown" then vim.treesitter.stop(buf) end
  vim.bo[buf].formatlistpat = vim.go.formatlistpat
  vim.b[buf].snacks_image_attached, vim.b[buf].notedown_opened = nil, nil
  require("notedown.breadcrumb").update_all()
end

-- For a config that has notedown's settings with its plugins, as { theme = "winter", ... }. Those in
-- notedown.lua (config.lua) count over these. notedown works without calling it.
function M.setup(opts)
  if opts and next(opts) then require("notedown.config").give(opts) end
end

-- Starts notedown, when the first note is opened or :Notedown is used. Until then only
-- plugin/notedown.lua has run, so that Neovim starts as fast as without it.
function M.load()
  if done then return end
  done = true

  require("notedown.config").setup()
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
  vim.api.nvim_create_autocmd("FileType", {
    group = "notedown",
    callback = function(ev)
      if ev.match ~= "notedown" and require("notedown.render").attached(ev.buf) then detach(ev.buf) end
    end,
  })
  -- The commands also work in the table of contents of a note that's being read.
  vim.api.nvim_create_autocmd("FileType", {
    group = "notedown",
    pattern = "notedown_*",
    callback = function(ev)
      if require("notedown.reading").active() then require("notedown.commands").attach(ev.buf) end
    end,
  })
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) then attach(buf) end
  end

  -- Give notes the same icon as markdown files.
  local ok, devicons = pcall(require, "nvim-web-devicons")
  if ok then
    devicons.set_icon({ nd = devicons.get_icons().md })
    devicons.set_icon_by_filetype({ notedown = "nd" })
  end
end

return M
