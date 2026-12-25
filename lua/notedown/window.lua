-- Finds the windows showing a note, and how wide its text can be.
--
-- What we draw belongs to the buffer, so a note open in several windows looks the same
-- in all of them. Code that depends on the width must use these functions rather than
-- pick a window itself.
--
-- Measure text with nvim_strwidth, never strdisplaywidth. The latter adds the indent of
-- wrapped lines when 'linebreak' and 'breakindent' are on.

local M = {}

local OLD = vim.fn.has("nvim-0.12") == 0

-- Whether we draw this buffer: a note that is a file, or a live preview (live.lua). Not
-- others with the filetype, such as a plugin's popups.
function M.is_note(buf)
  return vim.bo[buf].filetype == "notedown" and (vim.bo[buf].buftype == "" or vim.b[buf].notedown_live ~= nil)
end

-- The folder of the note, where links and pictures are looked for. Also for its preview.
function M.folder(buf) return vim.fs.dirname(vim.api.nvim_buf_get_name(vim.b[buf].notedown_live or buf)) end

-- The window whose cursor and options to use: the current one if it shows the buffer,
-- otherwise the first that does. nil if none do.
function M.of(buf)
  local win = vim.api.nvim_get_current_win()
  if vim.api.nvim_win_get_buf(win) == buf then return win end
  local first = vim.fn.bufwinid(buf)
  return first ~= -1 and first or nil
end

-- The columns for text in a window, without those for line numbers and signs.
function M.text_width(win)
  local info = vim.fn.getwininfo(win)[1]
  return info.width - info.textoff
end

-- The number of text columns in the narrowest and the widest window showing the buffer.
-- Drawings have to fit the narrowest. Only looks at this tab page if the note is open
-- in it.
function M.columns(buf)
  local here, narrowest, widest = false, nil, nil
  local tab = vim.api.nvim_get_current_tabpage()
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    local ours = vim.api.nvim_win_get_tabpage(win) == tab
    if ours and not here then here, narrowest, widest = true, nil, nil end
    if ours or not here then
      local columns = M.text_width(win)
      narrowest, widest = math.min(narrowest or columns, columns), math.max(widest or columns, columns)
    end
  end
  return narrowest, widest
end

-- The height of the lowest window showing the buffer.
function M.height(buf)
  local lowest
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    lowest = math.min(lowest or math.huge, vim.fn.getwininfo(win)[1].height)
  end
  return lowest
end

-- The columns (bytes from 0, as in blocks.lua) where each screen row of a line starts, if it's shown with
-- its text concealed. Before Neovim 0.13, it still takes as many rows as the typed text.
-- nil if that differs between windows.
function M.row_starts(buf, row)
  if vim.fn.has("nvim-0.13") == 1 then return { 0 } end
  local width, widest = M.columns(buf)
  local win = M.of(buf)
  if not win or width ~= widest then return end
  local starts, pad = {}, require("notedown.blocks").scan(buf).pad[row] or 0
  for column = 1, vim.fn.virtcol({ row + 1, "$" }, false, win) - 1, width do
    starts[#starts + 1] = vim.fn.virtcol2col(win, row + 1, column) - 1 - pad
    starts[#starts] = math.max(starts[#starts], 0)
  end
  return starts
end

-- The number of screen rows a line takes: virtual ones above it (such as images), and
-- its own (0 if hidden). A fold counts as its first line. `win` can be 0.
function M.rows_of(win, line)
  local size = vim.api.nvim_win_text_height(win, { start_row = line - 1, end_row = line - 1 })
  return size.fill, size.all - size.fill
end

-- The first line of each window when it was last drawn.
local drawn = {}
vim.api.nvim_set_decoration_provider(vim.api.nvim_create_namespace("notedown.window"), {
  on_win = function(_, win, _, top)
    drawn[win] = top + 1
    return false
  end,
})

vim.api.nvim_create_autocmd("WinClosed", {
  group = vim.api.nvim_create_augroup("notedown.window", { clear = true }),
  callback = function(ev) drawn[tonumber(ev.match)] = nil end,
})

-- When the page has moved, Neovim moves the lines on the screen and only draws the new ones.
-- If it passed hidden lines it moves them by the wrong amount, so one line is missing and
-- another is there twice. Call this before a scrolled window is drawn, to draw all of
-- it then.
function M.scrolled(win)
  vim.api.nvim_win_call(win, function()
    local top, before = vim.fn.line("w0"), drawn[win]
    -- Neovim draws everything anyway if it moved further than this.
    if not before or math.abs(before - top) > 3 * vim.fn.winheight(0) then return end
    local function hidden(from, to)
      for line = from, math.min(to, vim.fn.line("$")) do
        if select(2, M.rows_of(0, line)) == 0 then return true end
      end
    end
    local bottom = vim.fn.line("w$")
    -- Neovim 0.11 can get it wrong wherever they are on the page. And a jump down to the end
    -- of the file can leave its last lines out.
    if hidden(math.min(top, before), OLD and bottom + 1 or math.max(top, before))
      or top > before + 1 and bottom == vim.fn.line("$") then
      vim.api.nvim__redraw({ win = win, valid = false })
    end
  end)
end

-- If a wrapped line goes on below the window, Neovim may not draw it again when its marks
-- change after scrolling. So draw all of the window then.
function M.line_changed(buf, line)
  if line > vim.api.nvim_buf_line_count(buf) then return end
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    local rows = vim.api.nvim_win_call(win, function()
      return line >= vim.fn.line("w$") and line <= vim.fn.line("w$") + 1 and select(2, M.rows_of(0, line)) or 0
    end)
    if rows > 1 then vim.api.nvim__redraw({ win = win, valid = false }) end
  end
end

-- If the page starts at a hidden line, with none of the virtual lines above it showing,
-- Neovim draws a blank row there but puts the cursor a row higher than its line. So start
-- it a row earlier or later. `why` is how the page got there:
--
--   "up"     scrolled up: show the last virtual line, so that scrolling goes on from there
--   "down"   scrolled down: start at the next line that shows
--   "drawn"  the line was hidden just now: show what replaced it, up to half a window
function M.fix_top(win, why)
  vim.api.nvim_win_call(win, function()
    local v = vim.fn.winsaveview()
    if v.topfill > 0 then return end
    local above, own = M.rows_of(0, v.topline)
    if own > 0 or above == 0 then return end
    local some = math.min(above, math.floor(vim.fn.winheight(0) / 2))
    -- The cursor's own line, which is only hidden in reading mode.
    if v.lnum == v.topline then return vim.fn.winrestview({ topline = v.topline, topfill = some }) end
    if why ~= "down" then
      local fill = why == "up" and 1 or some
      -- That moves the lines down, so the cursor may have to go up to stay on the page.
      for line = v.lnum, math.max(v.topline + 1, v.lnum - vim.fn.winheight(0)), -1 do
        if select(2, M.rows_of(0, line)) > 0 then
          vim.fn.winrestview({ topline = v.topline, topfill = fill, lnum = line })
          vim.fn.winline() -- lets Neovim move the page if it has to
          local now = vim.fn.winsaveview()
          if now.topline == v.topline and now.topfill == fill then return end
          if why == "drawn" then break end
        end
      end
    end
    local top = v.topline
    repeat
      top = top + 1
      above, own = M.rows_of(0, math.min(top, vim.fn.line("$")))
    until above + own > 0 or top >= v.lnum
    vim.fn.winrestview({ topline = math.min(top, v.lnum), topfill = above, lnum = v.lnum, col = v.col, curswant = v.curswant })
  end)
end

return M
