-- Reading mode (:read) renders the whole note, even under the cursor, and makes it
-- read-only. Esc or :read again leaves it.
--
-- Raw mode (:raw) is the opposite: nothing is rendered, and the note can be edited as
-- typed. Only :raw again leaves it, since Esc is needed for editing. :read and :raw
-- also switch between the two.
--
-- Both use the note's own window, so other splits stay open and usable.

local M = {}

-- Keys that would change the text, disabled while reading.
M.EDIT_KEYS = { "i", "I", "a", "A", "o", "O", "s", "S", "c", "C", "x", "X", "d", "D",
  "p", "P", "r", "R", "J", "u", "U", ".", "<C-r>", "<C-a>", "<C-x>", "<", ">", "=" }

-- Window options while reading.
M.OPTIONS = { signcolumn = "no", foldcolumn = "0", cursorline = false,
  -- 0, since scroll.lua keeps the margin itself.
  scrolloff = 0, smoothscroll = true }

-- What to restore afterwards, or nil when not in either mode: { win, buf, raw,
-- modifiable, options (the window's), statusline, showtabline, maps (the note's own
-- mappings by mode, while reading) }.
local state

-- Window options to restore for notes that were left while being read, for example by
-- following a link. Neovim brings back a buffer's old window options when it's shown
-- again, and those would be reading mode's. Keyed by buffer.
local left = {}

local function set_options(win, options)
  for name, value in pairs(options) do
    -- 'scrolloff' also has a global value; set only the window's.
    vim.api.nvim_set_option_value(name, value, name == "scrolloff" and { scope = "local", win = win } or { win = win })
  end
end

-- Makes the note editable again, if it was being read, and brings back its own mappings.
local function writable(s)
  if not s.maps then return end
  vim.bo[s.buf].modifiable = s.modifiable
  for _, key in ipairs(M.EDIT_KEYS) do pcall(vim.keymap.del, { "n", "x" }, key, { buffer = s.buf }) end
  pcall(vim.keymap.del, "n", "<Esc>", { buffer = s.buf })
  require("notedown.scroll").detach()
  vim.api.nvim_buf_call(s.buf, function()
    for mode, maps in pairs(s.maps) do
      for _, map in ipairs(maps) do
        if vim.fn.maparg(map.lhs, mode, false, true).buffer ~= 1 then vim.fn.mapset(mode, false, map) end
      end
    end
  end)
  s.maps = nil
end

-- Puts the note back to normal.
local function release(s)
  if not vim.api.nvim_buf_is_valid(s.buf) then return end
  writable(s)
  local render = require("notedown.render")
  render.everywhere(s.buf, false)
  render.raw(s.buf, false)
end

-- Puts the window back to normal.
local function restore(s)
  if vim.api.nvim_win_is_valid(s.win) then set_options(s.win, s.options) end
  vim.o.statusline, vim.o.showtabline = s.statusline, s.showtabline
  pcall(function() require("lualine").hide({ unhide = true }) end)
end

local function exit()
  if not state then return end
  local s = state
  state = nil
  release(s)
  restore(s)
end

-- The status line. With a single global one, it shows the note's even from other
-- windows.
function M.statusline()
  local win = vim.g.statusline_winid
  if not state or not vim.api.nvim_win_is_valid(state.win) or vim.o.laststatus ~= 3 and win ~= state.win then return "  %t" end
  local name = vim.fs.basename(vim.api.nvim_buf_get_name(state.buf)):gsub("%%", "%%%%")
  local through = math.floor(100 * vim.fn.line(".", state.win) / vim.fn.line("$", state.win))
  return ("%%#Comment#  %s%s%%=%d%%%%  "):format(name, state.raw and "  ·  raw" or "", through)
end

-- Switches the note to reading mode or raw mode. Leaving with Esc also clears search
-- highlights, as many people have it mapped to.
local function look(raw)
  local buf = state.buf
  state.raw = raw
  set_options(state.win, M.OPTIONS)
  if raw then
    writable(state)
    set_options(state.win, { scrolloff = state.options.scrolloff, smoothscroll = state.options.smoothscroll })
  else
    state.maps = { n = vim.api.nvim_buf_get_keymap(buf, "n"), x = vim.api.nvim_buf_get_keymap(buf, "x") }
    vim.bo[buf].modifiable = false
    for _, key in ipairs(M.EDIT_KEYS) do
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

-- Starts reading the note in `state`.
local function take(raw)
  state.modifiable = vim.bo[state.buf].modifiable
  look(raw)
end

-- Runs when the window shows another file, after a link or Ctrl-o. Keeps reading if
-- it's a note, and leaves reading mode if not.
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
  if vim.bo[buf].filetype == "notedown" then
    state.buf = buf
    take(state.raw)
  else
    restore(state)
    state = nil
  end
end

-- With `localoptions` in 'sessionoptions', a session saved while reading has reading
-- mode's options and keys, but not the mode. So leave it.
local function session_loaded()
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    local buf = vim.api.nvim_win_get_buf(win)
    local reading = vim.bo[buf].filetype == "notedown" and not vim.bo[buf].modifiable and not (state and state.buf == buf)
      and vim.api.nvim_buf_call(buf, function() return vim.fn.maparg("i", "n") == "<Nop>" end)
    if reading then
      writable({ buf = buf, modifiable = true, maps = {} })
      require("notedown.lists").attach(buf)
      for name in pairs(M.OPTIONS) do vim.wo[win][name] = vim.go[name] end
    end
  end
end

-- A new split copies the reading window's options, so give it the note's normal ones.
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
  for name in pairs(M.OPTIONS) do options[name] = vim.wo[win][name] end
  -- -1 if the window uses the global value.
  options.scrolloff = vim.api.nvim_get_option_value("scrolloff", { scope = "local", win = win })
  state = { win = win, buf = buf, options = left[buf] or options, statusline = vim.o.statusline, showtabline = vim.o.showtabline,
    margin = options.scrolloff >= 0 and options.scrolloff or vim.go.scrolloff }
  left[buf] = nil
  pcall(function() require("lualine").hide({ place = { "statusline" }, unhide = false }) end)
  vim.o.showtabline = 0
  vim.o.statusline = "%!v:lua.require'notedown.reading'.statusline()"
  take(raw)
end

-- Turns reading mode (or raw mode, if `raw`) on or off, or switches between them. If
-- used in another note's window, it moves there.
function M.toggle(raw)
  raw = raw or false
  require("notedown.live").close()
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

M.leave = exit

function M.active() return state ~= nil end

-- The command that opens the note as it's shown now, and the window it's for, or nil if it's
-- shown normally. With M.show, a config can keep it when Neovim restarts, which sessions don't.
function M.command()
  if state then return state.raw and "Raw" or "Read", state.win end
  return require("notedown.live").command()
end

-- Goes to the mode of a command from M.command, or the normal one for nil. Unlike the
-- commands, it doesn't leave the mode if it's in it.
function M.show(command)
  if M.command() == command then return end
  require("notedown.live").close()
  exit()
  if command then vim.cmd(command) end
end

-- Opens a note in the mode of the settings, the first time that it's shown in a window. Not
-- if a session brings it back, in a diff, or if another note is being read or previewed.
local function first(event)
  local buf, win = event.buf, vim.api.nvim_get_current_win()
  if vim.bo[buf].filetype ~= "notedown" or vim.bo[buf].buftype ~= "" or vim.b[buf].notedown_opened then return end
  if vim.api.nvim_win_get_config(win).relative ~= "" or vim.wo[win].previewwindow then return end
  vim.b[buf].notedown_opened = true
  local mode = require("notedown.config").get("mode")
  if mode == "normal" or vim.g.SessionLoad == 1 then return end
  -- There's nothing to read in a new note.
  if mode == "read" and not vim.uv.fs_stat(vim.api.nvim_buf_get_name(buf)) then return end
  vim.schedule(function()
    if M.command() or vim.api.nvim_get_current_win() ~= win or vim.api.nvim_get_current_buf() ~= buf or vim.wo[win].diff then return end
    if mode == "live" then require("notedown.live").toggle() else M.toggle(mode == "raw") end
  end)
end

function M.setup()
  local group = vim.api.nvim_create_augroup("notedown.reading", { clear = true })
  vim.api.nvim_create_autocmd("BufWinEnter", { group = group, callback = switched })
  vim.api.nvim_create_autocmd("BufWinEnter", { group = group, callback = first })
  vim.api.nvim_create_autocmd("WinNew", { group = group, callback = split })
  vim.api.nvim_create_autocmd("SessionLoadPost", { group = group, callback = session_loaded })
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
