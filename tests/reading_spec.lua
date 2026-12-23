-- Reading mode (reading.lua), in the note's window beside others; and notes in several windows (window.lua).
local t = require("tests.t")
local reading = require("notedown.reading")

local LONG = "One line of text that is long enough to go over the edge of a window, and then over it again, and again after that."
local NOTE = { "# Title", "- item", "", LONG, "", ">> theorem Lagrange", "The order divides.", "<<" }

-- The windows' ids and widths.
local function layout()
  return vim.tbl_map(function(win) return { win, vim.api.nvim_win_get_width(win) } end, vim.api.nvim_tabpage_list_wins(0))
end

-- A panel at the side, as a file tree is, or along the bottom.
local function panel(side)
  local win = vim.api.nvim_open_win(vim.api.nvim_create_buf(false, true), false,
    { split = side, win = -1, width = side == "left" and 25 or nil, height = side == "below" and 6 or nil })
  vim.wo[win].winfixwidth, vim.wo[win].winfixheight = side == "left", side == "below"
  t.settle()
  return win
end

for _, side in ipairs({ "left", "below" }) do
  t.test("reading mode leaves a panel " .. side .. " as it is", function()
    vim.o.number, vim.o.signcolumn = true, "yes"
    t.open(NOTE)
    local note, other = vim.api.nvim_get_current_win(), panel(side)
    vim.wo[other].number = true
    local before = layout()
    vim.cmd("Read")
    t.settle()
    t.eq(layout(), before)
    t.eq({ vim.wo[note].number, vim.wo[note].signcolumn, vim.wo[other].number, vim.bo.modifiable }, { true, "no", true, false })
    -- to the panel and back, and closed and opened again
    vim.api.nvim_set_current_win(other)
    t.settle()
    t.ok(reading.active(), "still reading")
    vim.api.nvim_win_close(other, true)
    t.settle()
    other = panel(side)
    t.ok(reading.active(), "still reading")
    vim.api.nvim_set_current_win(note)
    t.keys("<Esc>")
    t.eq({ reading.active(), vim.wo[note].number, vim.wo[note].signcolumn, vim.bo.modifiable }, { false, true, "yes", true })
    t.eq(#vim.api.nvim_tabpage_list_wins(0), 2)
    vim.o.number, vim.o.signcolumn = false, "auto"
  end)
end

t.test("reading mode: closing its window, splitting it, and going to another note", function()
  vim.o.cursorline = true
  local a = t.open(NOTE, "a")
  local tabline, statusline = vim.o.showtabline, vim.o.statusline
  vim.cmd("Read")
  vim.cmd("vsplit")
  t.settle()
  t.eq(vim.wo.cursorline, true, "the split")
  vim.cmd("wincmd p")
  t.eq(vim.wo.cursorline, false)
  vim.cmd("quit")
  t.settle()
  t.eq({ reading.active(), vim.bo[a].modifiable, vim.o.showtabline, vim.o.statusline }, { false, true, tabline, statusline })
  vim.cmd("Read")
  local b = t.open({ "b" }, "b")
  t.eq({ reading.active(), vim.bo[a].modifiable, vim.bo[b].modifiable, vim.wo.cursorline }, { true, true, false, false })
  t.keys("<Esc>")
  t.eq(vim.wo.cursorline, true)
  vim.cmd.buffer(a)
  t.settle()
  t.eq({ vim.wo.cursorline, vim.bo.modifiable }, { true, true }, "back in the first")
  vim.o.cursorline = false
end)

t.test("a note in two windows is drawn for the narrower, from either", function()
  local buf = t.open(NOTE)
  local alone = t.marks(buf)
  vim.cmd("vsplit")
  vim.cmd("vertical resize 30")
  t.settle()
  local narrow = t.marks(buf)
  vim.cmd("wincmd p")
  t.settle()
  t.eq(t.marks(buf), narrow)
  for _, mark in ipairs(narrow) do t.ok(not mark:find('^3:%d+  inline " +"$'), "no spaces to justify: " .. mark) end
  vim.cmd("only")
  t.settle()
  t.eq(t.marks(buf), alone)
end)

t.test("a note in another tab page doesn't count, when it's in this one", function()
  local buf = t.open(NOTE)
  local alone = t.marks(buf)
  vim.cmd("tab split | vsplit | vertical resize 30")
  t.settle()
  t.ok(not vim.deep_equal(t.marks(buf), alone))
  vim.cmd("tabprevious")
  t.settle()
  -- (the tab line takes no columns)
  t.eq(t.marks(buf), alone)
  vim.cmd("tabonly")
end)

t.test("raw mode can be edited, and reading mode can't, switching between them", function()
  local buf = t.open(NOTE)
  local function first() return vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] end
  vim.o.scrolloff = 7
  vim.cmd("Raw")
  t.settle()
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  t.keys("x")
  t.keys("Aend<Esc>")
  t.eq(first(), " Titleend")
  t.eq(t.body()[2], "- item", "nothing rendered")
  t.keys("<Esc>")
  t.ok(reading.active(), "Esc doesn't leave it")
  t.eq(vim.wo.scrolloff, 7)
  t.keys("u")
  t.eq(first(), " Title")
  vim.cmd("Read")
  t.settle()
  t.keys("x")
  t.eq({ first(), vim.bo.modifiable, vim.wo.scrolloff }, { " Title", false, 0 })
  vim.cmd("Raw")
  t.keys("u")
  t.eq({ first(), vim.bo.modifiable }, { "# Title", true })
  vim.cmd("Raw")
  t.settle()
  t.eq({ reading.active(), vim.bo.modifiable, vim.wo.scrolloff }, { false, true, 7 })
  vim.o.scrolloff = 0
end)
