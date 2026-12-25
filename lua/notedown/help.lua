-- notedown's help, opened with :help or F1 in a note: a popup with what to write, the
-- commands and the keys. j and k scroll, q and Esc close it. :help with a topic still
-- opens Neovim's own help.

local M = {}

local ns = vim.api.nvim_create_namespace("notedown.help")

-- Sections of { what to type, what it does }.
local SECTIONS = {
  {
    title = "Write",
    { ">> note … <<", "a callout (also tip, important, warning, caution)" },
    { ">> theorem Name … <<", "a numbered block (also lemma, corollary, proposition, definition)" },
    { ">> proof … <<", "a proof, or an example, joined to the block right above it" },
    { "@name", "the theorem with that name, or number (@3.2.1), and a link to it" },
    { ">> python … <<", "highlighted code, in any language (js, rust, haskell …)" },
    { ">> output … <<", "what the code above it printed" },
    { "$\\phi: G \\to H$", "math in a line of text" },
    { ">> latex … <<", "typeset formulas, one per line" },
    { ">> mermaid … <<", "a diagram" },
    { ">> tikz … <<", "a TikZ drawing" },
    { '>> image 50 left "caption" … <<', "a picture file, half as wide as the text, on the left; right, center" },
    { ">> video auto loop mute … <<", "a video file, also with a size, side and caption; <Space> plays and pauses" },
    { ">> boxed … <<", "its lines in a box" },
    { ">> title … <<", "the note's title, larger still and centered (>> title boxed: in a box)" },
    { ">> subtitle … <<", "the same, smaller, on its own or in a title" },
    { "# ##", "large headings, drawn as images" },
    { "### to ######", "headings on a colored bar" },
    { "- 1. > ---", "bullets, numbers, quote bars, a line" },
    { "[x] [-]", "a checked and an unchecked box (also after -)" },
    { "*bold* _italic_ __underline__", "bold, italic, underlined" },
    { "==highlight== --struck--", "highlighted, struck through" },
    { "| a | b |", "a table; its second line, |--|--:|, aligns each column (--: right, :-: center); :|--|--:|: centers it" },
    { "[text](address)", "a link: a web page, note.nd, note.nd#Heading or #Heading" },
    { "[^label]", "a numbered footnote, its stub added at the end" },
  },
  {
    title = "Commands",
    { "Enter", "in a list, the next item; in an empty one, a level out, then out of the list" },
    { "Tab  Shift-Tab", "while writing a list item, a level in or out, with the items under it" },
    { "Enter", "opens the link under the cursor; Ctrl-o goes back" },
    { "K", "on a theorem or a reference to one, shows its proof and what refers to it" },
    { "Enter", "in a proof, example or output, folds it or unfolds it" },
    { "Shift-Enter", "in a code block, runs it, its output put under it; again stops it" },
    { ":toc", "table of contents: Enter jumps, q closes" },
    { ":read", "reading mode: Esc leaves" },
    { ":raw", "the note as typed, nothing rendered; :raw again goes back" },
    { ":live", "the note as typed, with a live preview on its left or below it; :live again closes it" },
    { ":live flip", "swap the two" },
    { ":setwidth 100", "text 100 columns wide (96 at least), centered; 0 fills the window" },
    { ":theme  :theme winter", "(or :themes) colors for notes: j/k to look, Enter keeps, Esc goes back" },
    { ":paste  :paste name", "saves the clipboard's picture in images/ and adds it below the cursor" },
    { ":autoindent", "indents what's in >> blocks by two spaces, which only shows in the text as typed" },
    { ":autoindent on", "does that each time a note is saved; :autoindent off stops it" },
    { ":config", "all settings, in one file; F1 there lists the defaults" },
    { ":export", "saves the note as a PDF, or as Markdown if the path ends in .md or .qmd" },
    { ":Notedown", "rendering off and on. :Notedown read and so on also work outside notes" },
    { ":help  F1", "this help; :help topic for nvim's" },
  },
}

-- The popup's lines, and their highlights as { row, from, to, group }.
local function contents()
  local key_width = 0
  for _, section in ipairs(SECTIONS) do
    for _, entry in ipairs(section) do key_width = math.max(key_width, vim.api.nvim_strwidth(entry[1])) end
  end
  local lines, hls = {}, {}
  for i, section in ipairs(SECTIONS) do
    if i > 1 then lines[#lines + 1] = "" end
    lines[#lines + 1] = " " .. section.title
    hls[#hls + 1] = { #lines - 1, 1, #lines[#lines], "NotedownH3" }
    for _, entry in ipairs(section) do
      local key = entry[1] .. (" "):rep(key_width - vim.api.nvim_strwidth(entry[1]))
      lines[#lines + 1] = "   " .. key .. "   " .. entry[2] .. " "
      hls[#hls + 1] = { #lines - 1, 3, 3 + #entry[1], "NotedownHelpKey" }
    end
  end
  return lines, hls
end

-- Shows lines in a popup in the middle of the screen, until q, Esc or F1. Returns its buffer.
function M.popup(lines, title, filetype)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].filetype = filetype

  local widest = 0
  for _, line in ipairs(lines) do widest = math.max(widest, vim.api.nvim_strwidth(line)) end
  -- The screen without the command line and the popup's border.
  local width = math.min(widest, vim.o.columns - 4)
  local height = math.min(#lines, vim.o.lines - vim.o.cmdheight - 4)
  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    row = math.floor((vim.o.lines - vim.o.cmdheight - height - 2) / 2),
    col = math.floor((vim.o.columns - width - 2) / 2),
    width = math.max(width, 1),
    height = math.max(height, 1),
    border = "rounded",
    title = title,
    title_pos = "center",
    style = "minimal",
  })
  vim.wo[win].wrap = false
  require("notedown.themes").popup(win)

  local function close()
    if vim.api.nvim_win_is_valid(win) then vim.api.nvim_win_close(win, true) end
  end
  for _, key in ipairs({ "q", "<Esc>", "<F1>" }) do
    vim.keymap.set("n", key, close, { buffer = buf, nowait = true })
  end
  vim.api.nvim_create_autocmd("WinLeave", { buffer = buf, once = true, callback = close })
  return buf
end

function M.open()
  local lines, hls = contents()
  local buf = M.popup(lines, " notedown ", "notedown_help")
  for _, hl in ipairs(hls) do
    vim.api.nvim_buf_set_extmark(buf, ns, hl[1], hl[2], { end_col = hl[3], hl_group = hl[4] })
  end
end

return M
