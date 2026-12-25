-- notedown: a note format for Neovim, built on markdown and rendered in the buffer.
--
-- What a note can contain:
--
--   markdown     headings, lists, checkboxes, quotes, lines, ==highlights==
--   blocks       >> blocks: callouts, code, math, diagrams, boxes
--   theorems     numbered theorems, definitions, proofs and so on
--   tables       | tables |, with borders and aligned columns
--   footnotes    [^label], numbered and collected at the end of the note
--   links        Enter opens the link under the cursor
--   images       formulas, diagrams, pictures, videos and large headings
--   typography   dashes, curly quotes, fractions, © ® ™
--
-- How it's drawn:
--
--   render       puts everything in the buffer, and shows the cursor's line as typed
--   queries      the language notes are parsed as: markdown with changes
--   justify      justified paragraphs
--   paragraphs   paragraphs with math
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
--   run          Shift-Enter runs a code block
--   locked       protects the output of code from edits
--   folds        Enter folds proofs, examples and outputs
--   reading      :read, reading mode, and :raw, which shows the note as typed
--   live         :live, a live preview beside the note as typed
--   scroll       smooth scrolling in reading mode
--   toc          :toc, a table of contents
--   export       :export, saves the note as a PDF
--   help         :help or F1

local M = {}

local done = false

-- Set up everything a note needs besides rendering.
local function note(buf)
  -- How far the wrapped lines of a list item are indented (see list_pattern in
  -- blocks.lua).
  vim.bo[buf].formatlistpat = require("notedown.blocks").list_pattern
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
  end
  vim.keymap.set("n", "<F1>", function() require("notedown.help").open() end, { buffer = buf, desc = "notedown help" })
end

-- Neovim only allows user commands that start with a capital letter. So that notes can
-- use lowercase ones, pressing Enter on :read, :raw, :toc, :theme and so on runs :Read,
-- :Raw, :Toc, :Theme instead.
--
-- Neovim's own commands still work, because they take an argument: ":read file" inserts
-- a file, and ":help topic" opens Neovim's help.
local LOWERCASE = { read = "Read", raw = "Raw", live = "Live", toc = "Toc", help = "Help", h = "Help", export = "Export",
  paste = "Paste", autoindent = "Autoindent", config = "Config" }

local function lowercase()
  local line = vim.fn.getcmdtype() == ":" and vim.fn.getcmdline() or ""
  local command = LOWERCASE[line]
  local width = line:match("^setwidth%s*(%d*)$")
  if width then command = vim.trim("Setwidth " .. width) end
  local theme = line:match("^themes?$") and "" or line:match("^themes?%s+(%S*)%s*$")
  if theme then command = vim.trim("Theme " .. theme) end
  local live = line:match("^live%s+(%S*)%s*$")
  if live then command = vim.trim("Live " .. live) end
  local autoindent = line:match("^autoindent%s+(%S*)%s*$")
  if autoindent then command = vim.trim("Autoindent " .. autoindent) end
  local paste = line:match("^paste%s+(.-)%s*$")
  if paste then command = vim.trim("Paste " .. paste) end
  -- Also in the table of contents of a note that's being read.
  local ours = vim.bo.filetype == "notedown" or vim.bo.filetype:find("^notedown_") and require("notedown.reading").active()
  if command and ours then
    return "<C-u>" .. command .. "<CR>"
  end
  -- Not one of ours. Ctrl-] first expands any abbreviation, which a mapping would skip.
  return vim.fn.wildmenumode() == 1 and "<CR>" or "<C-]><CR>"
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

-- Called once at startup by plugin/notedown.lua. It has to run before any note is
-- opened, because it's what makes Neovim treat .nd files as notes.
function M.setup()
  if done then return end
  done = true

  require("notedown.config").setup()
  vim.filetype.add({ extension = { nd = "notedown" } })
  require("notedown.queries").setup()
  require("notedown.highlights").setup()
  require("notedown.images").setup()
  require("notedown.render").setup()
  require("notedown.breadcrumb").setup()
  require("notedown.reading").setup()
  require("notedown.live").setup()
  require("notedown.width").setup()
  require("notedown.folds").setup()
  require("notedown.run").setup()
  require("notedown.themes").setup()
  require("notedown.autoindent").setup()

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
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) then attach(buf) end
  end

  -- Give notes the same icon as markdown files.
  local ok, devicons = pcall(require, "nvim-web-devicons")
  if ok then
    devicons.set_icon({ nd = devicons.get_icons().md })
    devicons.set_icon_by_filetype({ notedown = "nd" })
  end

  vim.api.nvim_create_user_command("Toc", function() require("notedown.toc").open() end,
    { desc = "Table of contents of the note" })
  vim.api.nvim_create_user_command("Notedown", function() require("notedown.render").toggle() end,
    { desc = "Toggle rendering notes" })
  vim.api.nvim_create_user_command("Export", function()
    require("notedown.live").to_editor()
    require("notedown.export_box").open()
  end, { desc = "Save the note as a PDF" })
  vim.api.nvim_create_user_command("Paste", function(args)
    require("notedown.live").to_editor()
    require("notedown.paste").paste(args.args)
  end, { nargs = "?", desc = "Add the clipboard's picture to the note" })
  vim.api.nvim_create_user_command("Help", function() require("notedown.help").open() end,
    { desc = "notedown's help" })
  vim.keymap.set("c", "<CR>", lowercase, { expr = true, desc = "Bare :read, :toc and :help in notes" })
end

return M
