-- The bar at the top of a note's window (its winbar). On the left is the note's name
-- and the headings the cursor is under. On the right is the section number, how far
-- through the note the cursor is, and the width of the text:
--
--   󰈙 ch1  ›  1.1 Information is Bits  ›  Bits and bytes   2/4 · 38% · 120 cols
--
-- Long titles are shortened with … to fit.

local M = {}

local SEP = "  ›  "

local function escape(text) return (text:gsub("%%", "%%%%")) end

function M.render()
  local win = vim.g.statusline_winid or vim.api.nvim_get_current_win()
  if not vim.api.nvim_win_is_valid(win) then return "" end
  local buf = vim.api.nvim_win_get_buf(win)
  if vim.bo[buf].filetype ~= "notedown" then return "" end

  local headings = require("notedown.headings")
  local list = headings.list(buf)
  local row = vim.api.nvim_win_get_cursor(win)[1] - 1
  local index = headings.current(list, row)

  -- The headings the cursor is under, one for each level.
  local path = {}
  for i = 1, index or 0 do
    local heading = list[i]
    for level = #path, 1, -1 do
      if path[level].level >= heading.level then table.remove(path, level) end
    end
    path[#path + 1] = heading
  end

  local name = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(buf), ":t:r")
  if name == "" then name = "[No Name]" end
  local left = " 󰈙 " .. name
  local lines = math.max(1, vim.api.nvim_buf_line_count(buf))
  local width = require("notedown.width")
  local text, full = width.columns(win)
  local cols = width.width > 0 and ("%d of %d cols"):format(text, full) or ("%d cols"):format(text)
  local right = ("%s/%d · %d%% · %s "):format(index or 0, #list, math.floor((row + 1) / lines * 100 + 0.5), cols)

  -- Shorten the longest title until everything fits.
  local titles = vim.tbl_map(function(h) return h.text end, path)
  local room = vim.api.nvim_win_get_width(win) - vim.api.nvim_strwidth(left .. right) - 2
  local function titles_width()
    local total = 0
    for _, t in ipairs(titles) do total = total + vim.api.nvim_strwidth(t) + #SEP end
    return total
  end
  while titles_width() > room do
    local longest, at = 0, nil
    for i, t in ipairs(titles) do
      local w = vim.api.nvim_strwidth(t)
      if w > longest then longest, at = w, i end
    end
    if not at or longest <= 4 then break end
    -- Measured in columns, since some characters are two wide.
    local cut, most = titles[at]:gsub("…$", ""), longest - 1 - vim.api.nvim_strwidth("…")
    while vim.api.nvim_strwidth(cut) > most do cut = vim.fn.strcharpart(cut, 0, vim.fn.strchars(cut) - 1) end
    titles[at] = cut .. "…"
  end

  local out = { "%#Comment#", escape(left) }
  for i, heading in ipairs(path) do
    out[#out + 1] = "%#Comment#" .. SEP
    out[#out + 1] = "%#NotedownH" .. heading.level .. "#" .. escape(titles[i])
  end
  out[#out + 1] = "%#Comment#%=" .. escape(right)
  return table.concat(out)
end

local EXPR = "%!v:lua.require'notedown.breadcrumb'.render()"

-- Adds the breadcrumb to a window showing a note, and removes it when the window shows
-- something else. Floating windows don't get one.
function M.update(win)
  if not vim.api.nvim_win_is_valid(win) then return end
  local buf = vim.api.nvim_win_get_buf(win)
  local note = require("notedown.window").is_note(buf)
  local floating = vim.api.nvim_win_get_config(win).relative ~= ""
  local wanted = note and not floating and require("notedown.config").get("breadcrumb")
  local current = vim.wo[win].winbar
  if wanted and current ~= EXPR then
    vim.wo[win].winbar = EXPR
  elseif not wanted and current == EXPR then
    vim.wo[win].winbar = ""
  end
end

function M.update_all()
  for _, win in ipairs(vim.api.nvim_list_wins()) do M.update(win) end
end

function M.setup()
  vim.api.nvim_create_autocmd({ "BufWinEnter", "FileType", "WinNew" }, {
    group = vim.api.nvim_create_augroup("notedown.breadcrumb", { clear = true }),
    callback = function() M.update(vim.api.nvim_get_current_win()) end,
  })
  M.update_all()
end

return M
