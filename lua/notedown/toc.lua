-- :toc, a popup listing the note's headings, opened at the current section. j/k move,
-- Enter jumps to a heading, and q or Esc closes it.

local M = {}

local ns = vim.api.nvim_create_namespace("notedown.toc")

function M.open()
  local src_win = vim.api.nvim_get_current_win()
  local buf = vim.api.nvim_win_get_buf(src_win)
  if vim.bo[buf].filetype ~= "notedown" then
    vim.notify("Table of contents: not a note (.nd)", vim.log.levels.WARN)
    return
  end
  local headings = require("notedown.headings")
  local list = headings.list(buf)
  if #list == 0 then
    vim.notify("Table of contents: no headings", vim.log.levels.INFO)
    return
  end
  local current = headings.current(list, vim.api.nvim_win_get_cursor(src_win)[1] - 1) or 1

  local lines, widest = {}, 0
  for i, heading in ipairs(list) do
    local mark = i == current and "▶ " or "  "
    lines[i] = mark .. ("  "):rep(heading.level - 1) .. heading.text .. " "
    widest = math.max(widest, vim.api.nvim_strwidth(lines[i]))
  end

  local popup = require("notedown.popup")
  local outline = popup.buffer(lines, "notedown_toc")
  for i, heading in ipairs(list) do
    vim.api.nvim_buf_set_extmark(outline, ns, i - 1, 0, {
      end_col = #lines[i],
      hl_group = "NotedownH" .. heading.level,
    })
  end

  local win = popup.open(outline, {
    relative = "win",
    win = src_win,
    row = 0,
    col = 0,
    width = math.max(10, math.min(widest, vim.api.nvim_win_get_width(src_win) - 4)),
    height = math.max(1, math.min(#list, vim.api.nvim_win_get_height(src_win) - 3)),
  }, { title = " Contents " })
  vim.wo[win].cursorline = true
  vim.api.nvim_win_set_cursor(win, { current, 0 })

  local function jump()
    local heading = list[vim.api.nvim_win_get_cursor(win)[1]]
    popup.close(win)
    if vim.api.nvim_win_is_valid(src_win) then
      vim.api.nvim_set_current_win(src_win)
      vim.api.nvim_win_set_cursor(src_win, { heading.row + 1, 0 })
      vim.cmd("normal! zt")
    end
  end
  vim.keymap.set("n", "<CR>", jump, { buffer = outline, nowait = true })
  popup.close_on(outline, { "q", "<Esc>" }, function() popup.close(win) end)
end

return M
