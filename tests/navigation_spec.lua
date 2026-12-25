-- The note's headings (headings.lua), the table of contents and the width.
local t = require("tests.t")
local headings = require("notedown.headings")

local NOTE = {
  "# Chapter *One*",       -- 1
  "intro",                 -- 2
  "## Bits -- `bytes` ##", -- 3
  "text",                  -- 4
  "```",                   -- 5
  "# not a heading",       -- 6
  "```",                   -- 7
  ">> python",             -- 8
  "# a comment",           -- 9
  "<<",                    -- 10
  "#hashtag",              -- 11
  "### [Linked](url)",     -- 12
  "end",                   -- 13
}

t.test("headings: levels, rows and plain text; not in fences or blocks", function()
  local buf = t.scratch(NOTE)
  t.eq(headings.list(buf), {
    { row = 0, level = 1, text = "Chapter One" },
    { row = 2, level = 2, text = "Bits — bytes" },
    { row = 11, level = 3, text = "Linked" },
  })
end)

local function winbar()
  return vim.api.nvim_eval_statusline(vim.wo.winbar, { winid = 0, use_winbar = true }).str
end

local function toc_window()
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if vim.bo[vim.api.nvim_win_get_buf(win)].filetype == "notedown_toc" then return win end
  end
end

t.test("table of contents: the headings, indented, on the current one", function()
  t.open({ "# One", "x", "## Two", "y", "# Three" })
  t.cursor(4)
  t.keys(":toc<CR>")
  local win = toc_window()
  t.ok(win, "opens")
  t.eq(vim.api.nvim_get_current_win(), win)
  t.eq(vim.api.nvim_buf_get_lines(0, 0, -1, false), { "  One ", "▶   Two ", "  Three " })
  t.eq(vim.api.nvim_win_get_cursor(win)[1], 2)
end)

t.test("table of contents: Enter jumps to the heading and closes it", function()
  local buf = t.open({ "# One", "x", "## Two", "y", "# Three" })
  vim.cmd("Toc")
  t.keys("j<CR>")
  t.eq(toc_window(), nil)
  t.eq(vim.api.nvim_get_current_buf(), buf)
  t.eq(vim.api.nvim_win_get_cursor(0)[1], 5)
end)

-- :setwidth (width.lua). On a screen of 160 columns.
local width = require("notedown.width")

local function pads()
  return vim.tbl_filter(function(win) return vim.w[win].notedown_pad == true end, vim.api.nvim_list_wins())
end

t.test("setwidth: the note's window that wide, centered, padded either side", function()
  vim.o.columns = 160
  local buf = t.open({ "# One", "x" })
  t.keys(":setwidth 100<CR>")
  t.settle()
  t.eq(#pads(), 2)
  t.eq(vim.api.nvim_get_current_buf(), buf)
  t.eq(vim.api.nvim_win_get_width(0), 100)
  local left = vim.api.nvim_win_get_width(pads()[1])
  t.ok(math.abs(left - vim.api.nvim_win_get_width(pads()[2])) <= 1, "centered")
  t.ok(winbar():find("100 of 160 cols", 1, true), winbar())
  vim.cmd("Setwidth 0")
  t.settle()
  t.eq(#pads(), 0)
  t.eq(vim.api.nvim_win_get_width(0), 160)
end)

t.test("setwidth: not while there's a split, and back once it closes", function()
  vim.o.columns = 160
  t.open({ "# One" })
  width.set(100)
  t.settle()
  vim.cmd("vsplit")
  t.settle()
  t.eq(#pads(), 0)
  vim.cmd("close")
  t.settle()
  t.eq(#pads(), 2)
  width.set(0)
end)
