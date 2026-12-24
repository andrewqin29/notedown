-- Pages that start at, or scroll past, hidden lines (window.lua): Neovim draws some of them
-- wrong on its own.
local t = require("tests.t")

-- Table rows too long for the window are hidden, with virtual lines in their place.
local function note()
  local lines = {}
  for i = 1, 60 do lines[i] = "line " .. i end
  local cell = ("some words "):rep(20)
  lines[19], lines[20], lines[21] = "", "| a | b |", "|---|---|"
  for i = 22, 24 do lines[i] = "| " .. cell .. " | " .. cell .. " |" end
  lines[25] = ""
  t.open(lines)
  vim.o.scrolloff = 0
end

local function screen()
  local rows = {}
  for row = 1, vim.o.lines - 1 do
    rows[row] = ""
    for col = 1, 40 do rows[row] = rows[row] .. vim.fn.screenstring(row, col) end
  end
  return rows
end

t.test("scrolling past hidden lines draws the page right, with the cursor on its line", function()
  note()
  for _, keys in ipairs({ { "G", "<C-y>", 45 }, { "G", "k", 58 }, { "G", "<C-u>", 4 }, { "gg", "<C-e>", 30 }, { "gg", "j", 58 } }) do
    t.keys(keys[1])
    for i = 1, keys[3] do
      t.keys(keys[2])
      local what = keys[2] .. " " .. i
      vim.cmd("redraw")
      local shown = screen()
      vim.cmd("redraw!")
      t.eq(shown, screen(), what)
      local line = vim.fn.getline(".")
      if line:find("^line") then
        t.ok(shown[vim.fn.win_screenpos(0)[1] + vim.fn.winline()]:find(line .. " ", 1, true), what .. ": the cursor's line")
      end
    end
    if keys[2] == "<C-y>" then t.eq(vim.fn.line("w0"), 1, "gets to the top") end
  end
end)
