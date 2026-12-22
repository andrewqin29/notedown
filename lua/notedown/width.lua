-- A fixed width for notes (:setwidth): :setwidth 100 keeps a note's text 100
-- columns wide (MIN at least), centered, however wide the screen (or as wide as the screen,
-- if that's less); :setwidth 0 goes back to filling the window. The
-- breadcrumb shows how many columns the text has, and of how many.
--
-- Nvim wraps text only at a window's edge, so the note's window is made
-- narrower: an empty window either side of it takes the rest of the screen.
-- They're there only while the note is the only window in the tab page (a
-- split puts things back as they were until it closes), can't be moved into,
-- and close with the note, so :q quits as usual. Justified text, images and
-- boxes follow the note's window, so they fit the width too.

local M = {}

-- The least it can be set to.
M.MIN = 96

-- The text's width in columns, 0 for the window's.
M.width = 0

local busy = false
local pad_buf

local function is_pad(win) return vim.w[win].notedown_pad == true end

local function pads()
  return vim.tbl_filter(is_pad, vim.api.nvim_tabpage_list_wins(0))
end

-- The windows of the tab page that aren't floating or padding.
local function others()
  return vim.tbl_filter(function(win)
    return not is_pad(win) and vim.api.nvim_win_get_config(win).relative == ""
  end, vim.api.nvim_tabpage_list_wins(0))
end

-- The note's window, while it's the only one.
local function note_window()
  local wins = others()
  if #wins ~= 1 then return nil end
  local buf = vim.api.nvim_win_get_buf(wins[1])
  if vim.bo[buf].filetype ~= "notedown" or vim.bo[buf].buftype ~= "" then return nil end
  return wins[1]
end

-- Columns before the text in a window (line numbers, signs).
local function textoff(win) return vim.fn.getwininfo(win)[1].textoff end

-- The text's width in the window, and the most it could have: the screen's
-- width less what comes before the text, while the window is the only one.
function M.columns(win)
  local info = vim.fn.getwininfo(win)[1]
  local full = #pads() > 0 and vim.o.columns - info.textoff or info.width - info.textoff
  return info.width - info.textoff, full
end

local function close_pads()
  for _, win in ipairs(pads()) do
    if vim.api.nvim_win_is_valid(win) then pcall(vim.api.nvim_win_close, win, true) end
  end
end

-- The window's separator blank while it's padded, and back as it was.
local function blank_separator(win, on)
  if on and vim.w[win].notedown_fillchars == nil then
    vim.w[win].notedown_fillchars = vim.wo[win].fillchars
    vim.wo[win].fillchars = vim.wo[win].fillchars .. (vim.wo[win].fillchars == "" and "" or ",") .. "vert: "
  elseif not on and vim.w[win].notedown_fillchars ~= nil then
    vim.wo[win].fillchars = vim.w[win].notedown_fillchars
    vim.w[win].notedown_fillchars = nil
  end
end

local function open_pad(note, side)
  if not (pad_buf and vim.api.nvim_buf_is_valid(pad_buf)) then
    pad_buf = vim.api.nvim_create_buf(false, true)
    vim.bo[pad_buf].bufhidden = "hide"
    vim.bo[pad_buf].modifiable = false
    vim.bo[pad_buf].filetype = "notedown_pad"
  end
  local win = vim.api.nvim_open_win(pad_buf, false, { split = side, win = note })
  vim.w[win].notedown_pad = true
  local wo = vim.wo[win]
  wo.number, wo.relativenumber, wo.cursorline, wo.winfixwidth = false, false, false, true
  wo.signcolumn, wo.foldcolumn, wo.statuscolumn, wo.winbar = "no", "0", "", ""
  wo.fillchars = "eob: ,vert: "
  wo.statusline = " "
  wo.winhighlight = "StatusLine:Normal,StatusLineNC:Normal,WinSeparator:Normal"
  require("notedown.themes").window(win)
  return win
end

-- Put the tab page's windows right: padding around the note when a width is
-- set and the note is the only window, none otherwise.
function M.layout()
  if busy then return end
  busy = true
  local ok, err = pcall(function()
    local note = note_window()
    local width = note and M.width > 0 and M.width + textoff(note)
    local sides = width and vim.o.columns - width - 2
    if not note or not width or sides < 2 then
      close_pads()
      for _, win in ipairs(others()) do blank_separator(win, false) end
      return
    end
    local current = pads()
    if #current ~= 2 then
      close_pads()
      current = { open_pad(note, "left"), open_pad(note, "right") }
    end
    local left = math.floor(sides / 2)
    local first = vim.api.nvim_win_get_position(current[1])[2] < vim.api.nvim_win_get_position(current[2])[2]
    local left_pad, right_pad = current[first and 1 or 2], current[first and 2 or 1]
    blank_separator(note, true)
    vim.api.nvim_win_set_width(left_pad, left)
    vim.api.nvim_win_set_width(right_pad, sides - left)
    vim.api.nvim_win_set_width(note, width)
  end)
  busy = false
  if not ok then vim.notify("notedown: " .. err, vim.log.levels.ERROR) end
end

function M.set(width)
  M.width = width > 0 and math.max(M.MIN, width) or 0
  M.layout()
end

function M.setup()
  local group = vim.api.nvim_create_augroup("notedown.width", { clear = true })
  local later = function() vim.schedule(M.layout) end
  vim.api.nvim_create_autocmd({ "WinNew", "WinClosed", "BufWinEnter", "FileType", "VimResized", "TabEnter" },
    { group = group, callback = later })
  -- Padding can't be moved into: back to the note.
  vim.api.nvim_create_autocmd("WinEnter", {
    group = group,
    callback = function()
      if busy or not is_pad(vim.api.nvim_get_current_win()) then return end
      vim.schedule(function()
        local note = others()[1]
        if note then vim.api.nvim_set_current_win(note) end
      end)
    end,
  })
  -- :q in the note closes its padding first, so it quits as usual.
  vim.api.nvim_create_autocmd("QuitPre", {
    group = group,
    callback = function()
      if #pads() > 0 and #others() == 1 then
        busy = true
        close_pads()
        busy = false
        later() -- (back, if the note stays: it has changes that aren't saved)
      end
    end,
  })

  vim.api.nvim_create_user_command("Setwidth", function(opts)
    if opts.args == "" then
      local text, full = M.columns(vim.api.nvim_get_current_win())
      local set = M.width > 0 and (M.width .. " columns") or "off (the window's width)"
      vim.notify(("Width: %s; the text has %d of %d columns"):format(set, text, full))
      return
    end
    local width = tonumber(opts.args)
    if not width then
      vim.notify("Setwidth: a number of columns, or 0 for the window's width", vim.log.levels.ERROR)
      return
    end
    M.set(math.floor(width))
    if width > 0 and width < M.MIN then vim.notify(("Width: %d columns, the least it can be"):format(M.MIN)) end
  end, { nargs = "?", desc = "Fix the width of notes' text, 0 to fill the window" })
end

return M
