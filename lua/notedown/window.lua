-- Finds the windows showing a note, and how wide its text can be.
--
-- What we draw belongs to the buffer, so a note open in several windows looks the same
-- in all of them. Code that depends on the width must use these functions rather than
-- pick a window itself.
--
-- Measure text with nvim_strwidth, never strdisplaywidth. The latter adds the indent of
-- wrapped lines when 'linebreak' and 'breakindent' are on.

local M = {}

-- Whether we draw this buffer: a note that is a file, or a live preview (live.lua). Not
-- others with the filetype, such as a plugin's popups.
function M.is_note(buf)
  return vim.bo[buf].filetype == "notedown" and (vim.bo[buf].buftype == "" or vim.b[buf].notedown_live ~= nil)
end

-- The window whose cursor and options to use: the current one if it shows the buffer,
-- otherwise the first that does. nil if none do.
function M.of(buf)
  local win = vim.api.nvim_get_current_win()
  if vim.api.nvim_win_get_buf(win) == buf then return win end
  local first = vim.fn.bufwinid(buf)
  return first ~= -1 and first or nil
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
      local info = vim.fn.getwininfo(win)[1]
      local columns = info.width - info.textoff
      narrowest, widest = math.min(narrowest or columns, columns), math.max(widest or columns, columns)
    end
  end
  return narrowest, widest
end

return M
