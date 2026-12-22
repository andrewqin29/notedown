-- Reading mode (:Read, or :read with nothing after it): the note
-- in a window WIDTH of the screen wide (0: all of it) on a plain black
-- backdrop, without line numbers, everything rendered even under the cursor,
-- read-only, and a minimal status line (the note's name and how far through it
-- you are). Moving around works as usual; Esc or :Read again goes back.
--
-- Raw reading mode (:Raw, or :raw) is the same, with nothing rendered: the
-- note's text as typed, images hidden. :Read and :Raw switch between the two.
--
-- The column is snacks.nvim's zen window. Closing it any way (:q, or moving to
-- another window) leaves reading mode too.

local M = {}

-- snacks reads a width up to 1 as a share of the screen, and 0 as all of it.
M.WIDTH, M.MIN = 0, 60

-- Keys that would change the text, made to do nothing while reading.
local EDIT_KEYS = { "i", "I", "a", "A", "o", "O", "s", "S", "c", "C", "x", "X", "d", "D",
  "p", "P", "r", "R", "J", "u", "U", ".", "<C-r>", "<C-a>", "<C-x>", "<", ">", "=" }

local state -- { buf, zen, below, modifiable, statusline, raw } while reading; below is the window under it

-- Make the note as it was.
local function release(s)
  if not vim.api.nvim_buf_is_valid(s.buf) then return end
  vim.bo[s.buf].modifiable = s.modifiable
  for _, key in ipairs(EDIT_KEYS) do pcall(vim.keymap.del, { "n", "x" }, key, { buffer = s.buf }) end
  require("notedown.lists").attach(s.buf) -- (its o)
  pcall(vim.keymap.del, "n", "<Esc>", { buffer = s.buf })
  local render = require("notedown.render")
  render.everywhere(s.buf, false)
  render.raw(s.buf, false)
end

local function exit()
  if not state then return end
  local s = state
  state = nil
  release(s)
  vim.o.statusline = s.statusline
  pcall(function() require("lualine").hide({ unhide = true }) end)
  if s.zen:valid() then s.zen:close() end
end

-- Rendered, or raw, and the status line saying which.
local function look(raw)
  state.raw = raw
  local render = require("notedown.render")
  render.everywhere(state.buf, not raw)
  render.raw(state.buf, raw)
  vim.o.statusline = "%#Comment#  %t" .. (raw and "  ·  raw" or "") .. "%=%p%%  "
end

-- Read the note in state: read-only, and Esc leaves reading mode (clearing
-- search highlights too, as Esc commonly does).
local function take(raw)
  local buf = state.buf
  state.modifiable = vim.bo[buf].modifiable
  vim.bo[buf].modifiable = false
  for _, key in ipairs(EDIT_KEYS) do
    vim.keymap.set({ "n", "x" }, key, "<Nop>", { buffer = buf, desc = "Reading mode: read-only" })
  end
  vim.keymap.set("n", "<Esc>", function()
    vim.cmd("nohlsearch")
    exit()
  end, { buffer = buf, desc = "Leave reading mode" })
  look(raw)
end

-- Another file came into the window, by a link or Ctrl-o: read it, if it's a
-- note, else leave reading mode for it.
local function switched()
  if not state or not state.zen or vim.api.nvim_get_current_win() ~= state.zen.win then return end
  local buf = vim.api.nvim_get_current_buf()
  if buf == state.buf then return end
  release(state)
  -- (the window below has it too: it's where leaving goes, with the cursor)
  if vim.api.nvim_win_is_valid(state.below) then vim.api.nvim_win_set_buf(state.below, buf) end
  state.buf = buf
  if vim.bo[buf].filetype == "notedown" then
    take(state.raw)
  else
    state.modifiable = vim.bo[buf].modifiable
    vim.schedule(exit)
  end
end

local function enter(raw)
  local buf = vim.api.nvim_get_current_buf()
  if vim.bo[buf].filetype ~= "notedown" then
    vim.notify("Reading mode is for notes (.nd)", vim.log.levels.WARN)
    return
  end

  state = { buf = buf, below = vim.api.nvim_get_current_win(), statusline = vim.o.statusline }
  local zen = Snacks.zen({
    toggles = {},
    show = { statusline = true, tabline = false },
    win = {
      -- Given as a function: snacks shows a "zoom" label in the top right of a
      -- window whose width is literally 0 (full width), but not of one whose
      -- width comes from a function, even one giving 0. The width set with
      -- :setwidth (width.lua) wins.
      width = function()
        local set = require("notedown.width").width
        return set > 0 and set or M.WIDTH
      end,
      min_width = M.MIN,
      backdrop = { blend = 0, transparent = false, bg = require("notedown.themes").backdrop() },
      wo = { number = false, relativenumber = false, signcolumn = "no",
        foldcolumn = "0", statuscolumn = "", cursorline = false },
    },
    on_close = function() vim.schedule(exit) end,
  })
  if not zen then
    state = nil
    return
  end
  state.zen = zen

  -- The breadcrumb stays at the top (floating windows don't get it otherwise).
  vim.w[zen.win].notedown_reading = true
  require("notedown.breadcrumb").update(zen.win)

  pcall(function() require("lualine").hide({ place = { "statusline" }, unhide = false }) end)
  take(raw)
end

-- Reading mode, or with raw raw reading mode: on, off, or switched to the
-- other.
function M.toggle(raw)
  raw = raw or false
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
  vim.api.nvim_create_autocmd("BufWinEnter", {
    group = vim.api.nvim_create_augroup("notedown.reading", { clear = true }),
    callback = switched,
  })
  vim.api.nvim_create_user_command("Read", function() M.toggle(false) end, { desc = "Toggle reading mode" })
  vim.api.nvim_create_user_command("Raw", function() M.toggle(true) end,
    { desc = "Toggle raw reading mode: nothing rendered" })
end

return M
