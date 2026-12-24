-- The live preview (live.lua).
local t = require("tests.t")

local NOTE = { "# Title", "", "Some *bold* text.", "" }
for i = 1, 120 do NOTE[#NOTE + 1] = i % 3 == 0 and "" or ("- item %d"):format(i) end

-- Opens a note and its preview. Returns the buffer and window of each.
local function open(lines, columns, rows)
  vim.o.columns, vim.o.lines = columns or 200, rows or 40
  local note = t.open(lines or NOTE)
  local editor = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  t.keys(":live<CR>")
  t.settle()
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if win ~= editor then return note, editor, vim.api.nvim_win_get_buf(win), win end
  end
end

local function text(buf) return vim.api.nvim_buf_get_lines(buf, 0, -1, false) end

t.test("the preview follows edits, and can't be edited", function()
  local note, editor, copy, preview = open()
  t.eq({ vim.api.nvim_get_current_win(), #t.marks(note) }, { editor, 0 }, "the note is as typed")
  t.ok(#t.marks(copy) > 0, "the preview is rendered")
  t.keys("ggOfirst<CR>second<Esc>")
  t.wait(300)
  t.eq(text(copy), text(note), "typed")
  t.keys("dGu")
  t.wait(300)
  t.eq(text(copy), text(note), "deleted and undone")
  local before = text(note)
  vim.api.nvim_set_current_win(preview)
  t.keys("ddix")
  t.eq({ text(note), text(copy) }, { before, before })
  t.keys("<Esc>")
  t.eq(vim.api.nvim_get_current_win(), editor)
end)

t.test("the preview is beside a wide window and below a tall one", function()
  local _, editor, _, preview = open(nil, 200, 40)
  local function beside() return vim.fn.win_screenpos(preview)[1] == vim.fn.win_screenpos(editor)[1] end
  t.ok(beside(), "wide")
  vim.o.columns, vim.o.lines = 80, 60
  t.settle()
  t.ok(not beside(), "tall")
end)

t.test(":live flip swaps the windows", function()
  local _, editor, _, preview = open(nil, 200, 40)
  local function before(axis) return vim.fn.win_screenpos(preview)[axis] < vim.fn.win_screenpos(editor)[axis] end
  t.ok(before(2), "the preview is on the left")
  t.keys("60Gzz:live flip<CR>")
  t.wait(300)
  t.ok(not before(2), "and then on the right")
  t.eq(vim.api.nvim_get_current_win(), editor)
  t.ok(math.abs(vim.api.nvim_win_get_width(editor) - vim.api.nvim_win_get_width(preview)) <= 1, "the same size")
  t.ok(math.abs(vim.fn.screenpos(preview, 60, 1).row - vim.fn.screenpos(editor, 60, 1).row) <= 1, "the same place")
  vim.o.columns, vim.o.lines = 80, 60
  t.settle()
  t.ok(before(1), "the preview is above")
  t.keys(":live flip<CR>")
  t.settle()
  t.ok(not before(1), "and below again")
end)

t.test("both windows show the same place, whichever moves", function()
  local _, editor, _, preview = open()
  local function row(win, line) return vim.fn.screenpos(win, line, 1).row end
  local function same(line, what)
    t.ok(row(preview, line) > 0 and math.abs(row(preview, line) - row(editor, line)) <= 1, what)
  end
  t.keys("80Gzz")
  t.wait(400)
  same(80, "the note moved")
  vim.api.nvim_set_current_win(preview)
  t.keys("20G")
  t.wait(700)
  t.eq(vim.api.nvim_win_get_cursor(editor)[1], 20)
  same(20, "the preview moved")
  vim.api.nvim_set_current_win(editor)
  t.keys("G")
  t.wait(400)
  t.eq(vim.fn.line("w$", preview), vim.fn.line("$", preview), "the end")
end)

t.test("closing either window goes back to the note as it was", function()
  for _, close in ipairs({ ":live<CR>", ":close<CR>", "<C-w>w:q<CR>", "<C-w>w:live<CR>" }) do
    local note, _, copy = open()
    t.keys(close)
    t.settle()
    t.eq({ #vim.api.nvim_tabpage_list_wins(0), vim.api.nvim_win_get_buf(0) }, { 1, note }, close)
    t.ok(#t.marks(note) > 0 and vim.bo.modifiable and not vim.api.nvim_buf_is_valid(copy), close)
  end
end)
