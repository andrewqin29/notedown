-- The floating windows of :help, :toc, :theme, :config's defaults and :export.

local M = {}

-- A read-only buffer with these lines, which is gone once it isn't shown.
function M.buffer(lines, filetype)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].filetype = filetype
  return buf
end

-- The position and size that put a popup in the middle of the screen, or as much of it as
-- fits without the command line and the popup's border.
function M.centered(width, height)
  local columns, rows = vim.o.columns, vim.o.lines - vim.o.cmdheight
  width, height = math.max(1, math.min(width, columns - 4)), math.max(1, math.min(height, rows - 4))
  return {
    relative = "editor",
    row = math.floor((rows - height - 2) / 2),
    col = math.floor((columns - width - 2) / 2),
    width = width,
    height = height,
  }
end

-- Opens a popup and goes to it. `place` has its position and size, and `config` the rest of
-- nvim_open_win's settings, such as its title. Returns the window.
function M.open(buf, place, config)
  local win = vim.api.nvim_open_win(buf, true, vim.tbl_extend("error", { border = "rounded", style = "minimal" }, place, config))
  vim.wo[win].wrap = false
  require("notedown.themes").popup(win)
  return win
end

function M.close(win)
  if vim.api.nvim_win_is_valid(win) then vim.api.nvim_win_close(win, true) end
end

-- Calls `close` for each of the keys, and when another window is entered.
function M.close_on(buf, keys, close)
  for _, key in ipairs(keys) do
    vim.keymap.set("n", key, function() close() end, { buffer = buf, nowait = true })
  end
  vim.api.nvim_create_autocmd("WinLeave", { buffer = buf, once = true, callback = function() close() end })
end

return M
