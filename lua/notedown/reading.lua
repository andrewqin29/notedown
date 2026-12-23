-- Reading mode (:Read, or :read with nothing after it): the note's window with everything
-- rendered even under the cursor, read-only, and a minimal status line (the note's name and
-- how far through it you are). Line numbers stay as they are. Moving around works as usual;
-- Esc or :Read again goes back.
--
-- Raw mode (:Raw, or :raw) looks the same with nothing rendered: the note's text as typed,
-- images hidden. It can be edited, so the keys are as usual there: Esc doesn't leave it, but
-- :Raw again does. :Read and :Raw switch between the two.
--
-- It's the note's own window, not one over the others: a file tree, a list of diagnostics
-- or any other split stays, can be used, opened and closed, and doesn't end it.

local M = {}

-- Keys that would change the text, made to do nothing while reading.
local EDIT_KEYS = { "i", "I", "a", "A", "o", "O", "s", "S", "c", "C", "x", "X", "d", "D",
  "p", "P", "r", "R", "J", "u", "U", ".", "<C-r>", "<C-a>", "<C-x>", "<", ">", "=" }

-- The window's options while reading.
local OPTIONS = { signcolumn = "no", foldcolumn = "0", cursorline = false,
  -- (scroll.lua keeps the margin)
  scrolloff = 0, smoothscroll = true }

-- While reading: { win, buf, raw, modifiable (the note's own), options (the window's own), statusline, showtabline }.
local state

-- The notes read in their window that it has left: nvim gives a note the options it had in
-- a window when it comes back, so then they're put right. By buffer, as state.options.
local left = {}

local function set_options(win, options)
  for name, value in pairs(options) do
    -- (these are nvim's too: only the window's)
    vim.api.nvim_set_option_value(name, value, name == "scrolloff" and { scope = "local", win = win } or { win = win })
  end
end

-- Let the note be changed, with its own keys.
local function writable(s)
  vim.bo[s.buf].modifiable = s.modifiable
  for _, key in ipairs(EDIT_KEYS) do pcall(vim.keymap.del, { "n", "x" }, key, { buffer = s.buf }) end
  require("notedown.lists").attach(s.buf) -- (its o)
  pcall(vim.keymap.del, "n", "<Esc>", { buffer = s.buf })
  require("notedown.scroll").detach()
end

-- Make the note as it was.
local function release(s)
  if not vim.api.nvim_buf_is_valid(s.buf) then return end
  writable(s)
  local render = require("notedown.render")
  render.everywhere(s.buf, false)
  render.raw(s.buf, false)
end

local function exit()
  if not state then return end
  local s = state
  state = nil
  release(s)
  if vim.api.nvim_win_is_valid(s.win) then set_options(s.win, s.options) end
  vim.o.statusline, vim.o.showtabline = s.statusline, s.showtabline
  pcall(function() require("lualine").hide({ unhide = true }) end)
end

-- The status line: about the note, whichever window you're in, unless each has its own.
function M.statusline()
  local win = vim.g.statusline_winid
  if not state or not vim.api.nvim_win_is_valid(state.win) or vim.o.laststatus ~= 3 and win ~= state.win then return "  %t" end
  local name = vim.fs.basename(vim.api.nvim_buf_get_name(state.buf)):gsub("%%", "%%%%")
  local through = math.floor(100 * vim.fn.line(".", state.win) / vim.fn.line("$", state.win))
  return ("%%#Comment#  %s%s%%=%d%%%%  "):format(name, state.raw and "  ·  raw" or "", through)
end

-- Rendered and read-only, where Esc leaves (clearing search highlights too, as Esc commonly
-- does); or raw.
local function look(raw)
  local buf = state.buf
  state.raw = raw
  set_options(state.win, OPTIONS)
  if raw then
    writable(state)
    set_options(state.win, { scrolloff = state.options.scrolloff, smoothscroll = state.options.smoothscroll })
  else
    vim.bo[buf].modifiable = false
    for _, key in ipairs(EDIT_KEYS) do
      vim.keymap.set({ "n", "x" }, key, "<Nop>", { buffer = buf, desc = "Reading mode: read-only" })
    end
    vim.keymap.set("n", "<Esc>", function()
      vim.cmd("nohlsearch")
      exit()
    end, { buffer = buf, desc = "Leave reading mode" })
    require("notedown.scroll").attach(state.win, buf, state.margin)
  end
  local render = require("notedown.render")
  render.everywhere(state.buf, not raw)
  render.raw(state.buf, raw)
  vim.cmd("redrawstatus")
end

-- Read the note in state.
local function take(raw)
  state.modifiable = vim.bo[state.buf].modifiable
  look(raw)
end

-- Another file came into the window, by a link or Ctrl-o: read it, if it's a
-- note, else leave reading mode for it.
local function switched()
  local win = vim.api.nvim_get_current_win()
  local buf = vim.api.nvim_win_get_buf(win)
  if not state or win ~= state.win then
    if left[buf] and vim.bo[buf].filetype == "notedown" then
      set_options(win, left[buf])
      left[buf] = nil
    end
    return
  end
  if buf == state.buf then return end
  release(state)
  left[state.buf] = state.options
  state.buf = buf
  if vim.bo[buf].filetype == "notedown" then
    take(state.raw)
  else
    state.modifiable = vim.bo[buf].modifiable
    exit()
  end
end

-- A window split off the one being read has its options: give it the note's own.
local function split()
  local win = vim.api.nvim_get_current_win()
  if state and win ~= state.win and vim.api.nvim_win_get_buf(win) == state.buf then set_options(win, state.options) end
end

local function enter(raw)
  local win = vim.api.nvim_get_current_win()
  local buf = vim.api.nvim_win_get_buf(win)
  if vim.bo[buf].filetype ~= "notedown" then
    vim.notify("Reading mode is for notes (.nd)", vim.log.levels.WARN)
    return
  end
  local options = {}
  for name in pairs(OPTIONS) do options[name] = vim.wo[win][name] end
  -- (-1 when it goes by nvim's)
  options.scrolloff = vim.api.nvim_get_option_value("scrolloff", { scope = "local", win = win })
  state = { win = win, buf = buf, options = left[buf] or options, statusline = vim.o.statusline, showtabline = vim.o.showtabline,
    margin = options.scrolloff >= 0 and options.scrolloff or vim.go.scrolloff }
  left[buf] = nil
  pcall(function() require("lualine").hide({ place = { "statusline" }, unhide = false }) end)
  vim.o.showtabline = 0
  vim.o.statusline = "%!v:lua.require'notedown.reading'.statusline()"
  take(raw)
end

-- Reading mode, or with raw raw mode: on, off, or switched to the
-- other. From another note's window, it moves there.
function M.toggle(raw)
  raw = raw or false
  local win = vim.api.nvim_get_current_win()
  if state and win ~= state.win and vim.bo[vim.api.nvim_win_get_buf(win)].filetype == "notedown" then exit() end
  if not state then
    enter(raw)
  elseif state.raw == raw then
    exit()
  else
    look(raw)
  end
end

function M.active() return state ~= nil end

function M.setup()
  local group = vim.api.nvim_create_augroup("notedown.reading", { clear = true })
  vim.api.nvim_create_autocmd("BufWinEnter", { group = group, callback = switched })
  vim.api.nvim_create_autocmd("WinNew", { group = group, callback = split })
  vim.api.nvim_create_autocmd("WinClosed", {
    group = group,
    callback = function(event)
      if state and tonumber(event.match) == state.win then exit() end
    end,
  })
  vim.api.nvim_create_user_command("Read", function() M.toggle(false) end, { desc = "Toggle reading mode" })
  vim.api.nvim_create_user_command("Raw", function() M.toggle(true) end,
    { desc = "Toggle raw mode: nothing rendered" })
end

return M
