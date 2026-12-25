-- The popup about a theorem or formula: its text, its proof, and every line that refers to it, in
-- all of the project's notes (index.lua). Enter on @lagrange opens it if the theorem is in
-- another note, and K does for any. Enter on one of its lines goes there: to the place that
-- refers to it, or to the theorem.

local M = {}

local MOST = 80 -- columns of text

-- The rows of the theorem and of its proof, which comes next.
local function parts(buf, scan, block)
  local theorems = require("notedown.theorems")
  local last = block.last
  for _, other in ipairs(theorems.list(buf, scan)) do
    if other.kind.proof and other.first > block.last and #other.parents == #block.parents then
      local between = table.concat(vim.list_slice(scan.lines, block.last + 2, other.first))
      if not between:find("%S") then last = other.last end
      break
    end
  end
  local numbers = {}
  local all = vim.list_extend(vim.list_slice(theorems.list(buf, scan)), theorems.equations(buf, scan))
  table.sort(all, function(a, b) return a.first < b.first end)
  for _, other in ipairs(all) do
    if other.number and other.first >= block.first and other.first <= last then numbers[#numbers + 1] = other.number end
  end
  return vim.list_slice(scan.lines, block.first + 1, last + 1), numbers
end

local function title_of(path) return vim.fn.fnamemodify(path, ":t:r") end

-- Shows it for a target from index.lua, or { path, label, row, reference }. `buf` is the note
-- it's opened from.
function M.open(buf, target)
  local index, links = require("notedown.index"), require("notedown.links")
  local note = target.path == vim.api.nvim_buf_get_name(buf) and buf or index.buffer(target.path)
  if not note then return links.go(target) end
  local scan = require("notedown.blocks").scan(note)
  local block = scan.block[target.row]
  local found = target.label and require("notedown.theorems").find(note, scan, target.label)
  -- It may have moved since the note was read, with another block now on its row.
  if target.label and not (block and block.label == target.label) then block = found end
  if not block or not (block.kind.theorem or block.kind.math) then return links.go(target) end
  target.row = block.first
  local lines, numbers = parts(note, scan, block)

  local places = {}
  local citing = target.label and index.citing(buf, target) or {}
  vim.list_extend(lines, { "", citing[1] and "### Referred to in" or "Nothing refers to it." })
  for _, place in ipairs(citing) do
    lines[#lines + 1] = ("- %s, line %d: %s"):format(title_of(place.path), place.row + 1, (place.text:gsub("^[->]+%s+", "")))
    places[#lines] = place
  end

  local popup = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(popup, 0, -1, false, lines)
  vim.bo[popup].bufhidden = "wipe"
  vim.b[popup].notedown_numbers = numbers
  -- Draws it as a note in the folder of the one it's from. (bufadd doesn't open that.)
  vim.b[popup].notedown_live = target.path ~= "" and vim.fn.bufadd(target.path) or buf
  local width = math.max(20, math.min(MOST, vim.o.columns - 4))
  local function size(height)
    height = math.max(1, math.min(height, vim.o.lines - vim.o.cmdheight - 4))
    return { relative = "editor", width = width, height = height, col = math.floor((vim.o.columns - width - 2) / 2),
      row = math.max(0, math.floor((vim.o.lines - vim.o.cmdheight - height - 2) / 2)) }
  end
  local win = vim.api.nvim_open_win(popup, true, vim.tbl_extend("force", size(#lines), {
    border = "rounded", title = (" %s · %s "):format(target.reference, title_of(target.path)), title_pos = "center", style = "minimal",
  }))
  vim.bo[popup].filetype = "notedown"
  vim.bo[popup].modifiable = false
  vim.wo[win].winbar = ""
  require("notedown.themes").popup(win)
  -- As tall as what's drawn.
  local render = require("notedown.render")
  render.everywhere(popup, true)
  render.drawn(popup, function()
    if vim.api.nvim_win_is_valid(win) then vim.api.nvim_win_set_config(win, size(vim.api.nvim_win_text_height(win, {}).all)) end
  end)

  local function close()
    if vim.api.nvim_win_is_valid(win) then vim.api.nvim_win_close(win, true) end
  end
  for _, key in ipairs({ "q", "<Esc>", "K" }) do vim.keymap.set("n", key, close, { buffer = popup, nowait = true }) end
  vim.keymap.set("n", "<CR>", function()
    local place = places[vim.api.nvim_win_get_cursor(win)[1]] or target
    close()
    links.go(place)
  end, { buffer = popup, desc = "Go to what this line is about" })
  vim.api.nvim_create_autocmd("WinLeave", { buffer = popup, once = true, callback = close })
end

return M
