-- The windows showing a note, and how wide its text is. Marks belong to a buffer, not to
-- a window, so a note in several windows is drawn once for all of them: everything that
-- depends on the width goes by these, never by a window of its own choosing.
--
-- (Text is measured with vim.api.nvim_strwidth throughout, not strdisplaywidth,
-- which measures as if in the current window: with 'linebreak' and
-- 'breakindent' on, text wider than the window counts the indent of each
-- wrapped line too.)

local M = {}

-- The window whose cursor and options count: the current one when it shows the buffer, else
-- the first showing it. nil when no window shows it.
function M.of(buf)
  local win = vim.api.nvim_get_current_win()
  if vim.api.nvim_win_get_buf(win) == buf then return win end
  local first = vim.fn.bufwinid(buf)
  return first ~= -1 and first or nil
end

-- The columns for text in the narrowest of the windows showing the buffer, which what's
-- drawn has to fit, and in the widest: of those in this tab page, if there are any.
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
