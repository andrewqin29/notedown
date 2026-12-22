-- The note's headings (headings.lua), the breadcrumb and the table of
-- contents.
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

t.test("headings: the section a row is in", function()
  local list = headings.list(t.scratch({ "intro", "# A", "x", "## B", "y" }))
  t.eq(headings.current(list, 0), nil)
  t.eq(headings.current(list, 1), 1)
  t.eq(headings.current(list, 2), 1)
  t.eq(headings.current(list, 4), 2)
end)

t.test("headings: worked out again after a change", function()
  local buf = t.scratch({ "# A" })
  t.eq(#headings.list(buf), 1)
  vim.api.nvim_buf_set_lines(buf, -1, -1, false, { "# B" })
  t.eq(#headings.list(buf), 2)
end)

local function winbar()
  return vim.api.nvim_eval_statusline(vim.wo.winbar, { winid = 0, use_winbar = true }).str
end

t.test("breadcrumb: the note's name, the headings above the cursor, where you are", function()
  t.open({ "# One", "x", "## Two", "y", "# Three", "z" }, "chapter")
  t.cursor(4)
  local bar = winbar()
  t.ok(vim.startswith(bar, " 󰈙 chapter  ›  One  ›  Two"), bar)
  t.ok(bar:find("2/3 · 57%% · 80 cols $"), bar)
  t.cursor(6)
  t.ok(winbar():find("󰈙 chapter  ›  Three", 1, true), winbar())
end)

t.test("breadcrumb: long titles are cut short to fit", function()
  t.open({ "# " .. ("Very long chapter title "):rep(3), "## " .. ("Long section "):rep(4), "x" })
  vim.cmd("vsplit")
  vim.cmd("vertical resize 50")
  t.cursor(3)
  local bar = winbar()
  t.ok(bar:find("…", 1, true), bar)
  t.ok(vim.fn.strdisplaywidth(bar) <= 50, bar)
end)

t.test("breadcrumb: only in notes' windows", function()
  t.open({ "# A" })
  t.ok(vim.wo.winbar ~= "", "a note")
  vim.cmd("enew")
  t.eq(vim.wo.winbar, "")
end)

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

t.test("table of contents: q closes it", function()
  t.open({ "# One" })
  vim.cmd("Toc")
  t.keys("q")
  t.eq(toc_window(), nil)
end)

t.test("table of contents: not for a note without headings", function()
  t.open({ "no headings" })
  local notify, said = vim.notify, nil
  vim.notify = function(msg) said = msg end
  vim.cmd("Toc")
  vim.notify = notify
  t.eq(said, "Table of contents: no headings")
  t.eq(toc_window(), nil)
end)

t.test(":toc and :read typed in a note are :Toc and :Read", function()
  t.open({ "# One" })
  t.keys(":toc<CR>")
  t.ok(toc_window(), ":toc opens it")
end)

local function help_window()
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if vim.bo[vim.api.nvim_win_get_buf(win)].filetype == "notedown_help" then return win end
  end
end

t.test("help: :help, :h and F1 open it in a note, centered; q and Esc close it", function()
  t.open({ "# One" })
  for _, open in ipairs({ ":help<CR>", ":h<CR>", "<F1>" }) do
    t.keys(open)
    local win = help_window()
    t.ok(win, open)
    local config = vim.api.nvim_win_get_config(win)
    t.ok(math.abs(2 * config.col + config.width + 2 - vim.o.columns) <= 1, "centered")
    t.keys(open == "<F1>" and "<Esc>" or "q")
    t.eq(help_window(), nil, open)
  end
end)

t.test("help: :help with a topic, or outside a note, is nvim's", function()
  t.open({ "# One" })
  t.keys(":help options<CR>")
  t.eq(help_window(), nil)
  t.eq(vim.bo.buftype, "help")
  vim.cmd("only")
  vim.cmd("enew")
  t.keys(":help<CR>")
  t.eq(help_window(), nil)
  t.eq(vim.bo.buftype, "help")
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

t.test("setwidth: the padding can't be moved into", function()
  vim.o.columns = 160
  t.open({ "# One" })
  local note = vim.api.nvim_get_current_win()
  width.set(100)
  t.keys("<C-w>h")
  t.settle()
  t.eq(vim.api.nvim_get_current_win(), note)
  width.set(0)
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

t.test("setwidth: wider than the screen fills it; not for other files", function()
  vim.o.columns = 160
  t.open({ "# One" })
  width.set(200)
  t.settle()
  t.eq(#pads(), 0)
  width.set(100)
  vim.cmd("enew")
  t.settle()
  t.eq(#pads(), 0)
  width.set(0)
end)

t.test("setwidth: 96 columns at least, or 0", function()
  vim.o.columns = 160
  t.open({ "# One" })
  local said, notify = nil, vim.notify
  vim.notify = function(text) said = text end
  for _, case in ipairs({ { "1", 96, true }, { "95", 96, true }, { "96", 96 }, { "120", 120 }, { "0", 0 } }) do
    said = nil
    vim.cmd("Setwidth " .. case[1])
    t.eq({ width.width, said ~= nil }, { case[2], case[3] or false }, case[1])
  end
  vim.notify = notify
end)

t.test("]] and [[ go to the next and previous headings, with counts", function()
  t.open({ "# A", "x", "## B", ">> python", "# no", "<<", "## C" })
  t.cursor(2)
  t.keys("]]")
  t.eq(vim.fn.line("."), 3)
  t.keys("]]")
  t.eq(vim.fn.line("."), 7)
  t.keys("2[[")
  t.eq(vim.fn.line("."), 1)
end)

t.test("breadcrumb: a long title of wide characters is cut short", function()
  for _, width in ipairs({ 80, 63, 40, 20 }) do
    vim.o.columns = width
    t.open({ "# " .. ("漢字"):rep(60), "", "x" })
    t.cursor(3)
    t.ok(vim.api.nvim_strwidth(t.screen()[1]) <= width, width)
  end
  vim.o.columns = 80
end)

t.test("setwidth: stays when :q is refused", function()
  vim.o.columns = 160
  local hidden = vim.o.hidden
  vim.o.hidden = false
  t.open({ "text" })
  vim.cmd("Setwidth 100")
  t.settle()
  local windows = #vim.api.nvim_list_wins()
  vim.api.nvim_buf_set_lines(0, 0, 1, false, { "changed" })
  pcall(vim.cmd, "quit")
  t.settle()
  t.eq(#vim.api.nvim_list_wins(), windows)
  vim.bo.modified = false
  vim.cmd("Setwidth 0")
  vim.o.hidden, vim.o.columns = hidden, 80
  t.settle()
end)

t.test("command-line abbreviations are put in full on Enter", function()
  vim.cmd("cabbrev hi let g:hi_ran = 1")
  t.keys(":hi<CR>")
  vim.cmd("cunabbrev hi")
  t.eq(vim.g.hi_ran, 1)
end)

t.test("headings: only marks are taken out", function()
  local plain = headings.plain
  t.eq(plain("2 * 3 * 4"), "2 * 3 * 4")
  t.eq(plain("==a== _b c_ --d-- __e__ *f*[^1]"), "a b c d e f")
  t.eq(plain("snake_case_name and `a_b_c` \\*x\\* \\$5 [^a"), "snake_case_name and a_b_c *x* $5 [^a")
  t.eq(plain("![pic](x.png) $a_1 * b_2 * c$"), "pic $a_1 * b_2 * c$")
end)
