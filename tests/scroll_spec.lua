-- Scrolling in reading mode (scroll.lua): a row for each j, over things of many rows too.
local t = require("tests.t")

-- (keys come faster here than anyone types them)
local scroll = require("notedown.scroll")
local HOLD = scroll.HOLD
scroll.HOLD = 0

local extra = vim.api.nvim_create_namespace("scroll_spec")

-- A note with something of many rows by every tenth line, as images are: under it, or in place
-- of the two lines after it.
local function note(hidden)
  local lines = {}
  for i = 1, 100 do lines[i] = "line " .. i end
  lines[45] = ("words "):rep(60)
  t.open(lines)
  for i = 10, 90, 10 do
    local rows = {}
    for k = 1, 9 do rows[k] = { { ("image %d %d"):format(i, k) } } end
    vim.api.nvim_buf_set_extmark(0, extra, i - 1, 0, { virt_lines = rows })
    if hidden then vim.api.nvim_buf_set_extmark(0, extra, i, 0, { end_row = i + 1, end_col = 7, conceal_lines = "" }) end
  end
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
end

-- How far up the page went: the row its second line is on after, on the screen before.
local function shift(before, after)
  for by = 0, 20 do
    local same = true
    for i = 2, #before - 21 do same = same and after[i] == before[i + by] end
    if same then return by end
  end
end

for _, hidden in ipairs({ false, true }) do
  t.test("j and k move the page a row each" .. (hidden and ", past hidden lines" or ""), function()
    vim.o.scrolloff = 15
    note(hidden)
    vim.cmd("Read")
    t.settle()
    local before, moved = t.body(), 0
    local tops = { before[2] }
    for i = 1, 60 do
      t.keys("j")
      local after = t.body()
      local by = shift(before, after)
      t.ok(by == 1 or by == 0 and moved == 0, "press " .. i)
      moved, before = moved + by, after
      if by == 1 then tops[#tops + 1] = after[2] end
      local row = vim.fn.winline()
      t.ok(row <= vim.fn.winheight(0) - 14, "the margin")
    end
    t.ok(moved > 35, moved)
    -- the same pages on the way back
    for i = #tops - 1, 1, -1 do
      for _ = 1, 40 do
        t.keys("k")
        if t.body()[2] ~= tops[i + 1] then break end
      end
      t.eq(t.body()[2], tops[i])
    end
    vim.cmd("Read")
    vim.o.scrolloff = 0
  end)
end

t.test("to the note's end and start, with counts, the wheel and half pages", function()
  note(true)
  vim.o.scrolloff = 5
  vim.cmd("Read")
  t.settle()
  t.keys("400j")
  t.wait(700)
  t.eq(vim.fn.line("."), vim.fn.line("$"))
  local last = t.body()
  t.keys("j")
  t.eq(t.body(), last, "no further")
  t.keys("400k")
  t.wait(700)
  t.eq({ vim.fn.line("."), vim.fn.line("w0") }, { 1, 1 })
  local before = t.body()
  t.keys("<C-d>")
  t.wait(600)
  local after = t.body()
  t.eq(after[2], before[2 + math.floor(vim.fn.winheight(0) / 2)])
  t.keys("<C-u>")
  t.wait(600)
  t.eq(t.body(), before)
  -- the cursor stays on its row, where it can
  t.keys("8j")
  t.wait(600)
  local row = vim.fn.winline()
  t.keys("3<C-e>")
  t.wait(600)
  t.eq({ t.body()[2], vim.fn.winline() }, { before[5], row })
  vim.cmd("Read")
  vim.o.scrolloff = 0
end)

t.test("a jump keeps the margin, and leaving gives the window its own back", function()
  note(false)
  vim.o.scrolloff = 6
  vim.cmd("Read")
  t.keys("30G")
  t.ok(vim.fn.line("w0") < 12, "it glides there")
  t.wait(700)
  t.eq(vim.fn.line("."), 30)
  t.ok(vim.fn.winline() >= 7 and vim.fn.winline() <= vim.fn.winheight(0) - 6, vim.fn.winline())
  t.keys("<Esc>")
  t.eq({ vim.wo.scrolloff, vim.wo.smoothscroll, vim.fn.maparg("j", "n") }, { 6, false, "" })
  t.eq(vim.api.nvim_get_option_value("scrolloff", { scope = "local" }), -1)
  vim.o.scrolloff = 0
end)

t.test("a held key draws one row at a time", function()
  note(true)
  vim.cmd("Read")
  t.keys("20G")
  t.wait(700)
  scroll.HOLD = HOLD
  local screens = { t.body() }
  local render = require("notedown.render")
  local stepped = render.stepped
  render.stepped = function(buf)
    stepped(buf)
    screens[#screens + 1] = t.body()
  end
  for _ = 1, 24 do
    t.keys("j")
    t.wait(20)
  end
  t.wait(400)
  render.stepped = stepped
  scroll.HOLD = 0
  local rows = 0
  for i = 2, #screens do
    local by = shift(screens[i - 1], screens[i])
    t.ok(by == 0 or by == 1, ("frame %d: %s rows"):format(i, by))
    rows = rows + by
  end
  t.ok(rows > 10, rows)
  vim.cmd("Read")
end)

t.test("a table and a paragraph taller than the window go by a row at a time", function()
  local lines = { "| a | b |", "|---|---|" }
  for i = 1, 60 do lines[#lines + 1] = ("| R%d %s | %d |"):format(i, ("words "):rep(12 + i % 19), i) end
  local words = {}
  for i = 1, 400 do words[i] = "word" .. i end
  vim.list_extend(lines, { "", table.concat(words, " "), "" })
  for i = 1, 40 do lines[#lines + 1] = "line " .. i end
  t.open(lines)
  vim.cmd("Read")
  t.settle()
  local seen = {}
  for key, line in vim.spairs({ j = vim.fn.line("$"), k = 1 }) do
    vim.api.nvim_win_set_cursor(0, { line == 1 and vim.fn.line("$") or 1, 0 })
    t.settle()
    t.wait(600)
    for i = 1, 250 do
      if vim.fn.line(".") == line then break end
      local before = t.body()
      t.keys(key)
      local after = t.body()
      t.ok((key == "j" and shift(before, after) or key == "k" and shift(after, before) or 9) <= 1, key .. " " .. i)
      for row in table.concat(after, "\n"):gmatch("│ R(%d+) ") do seen[tonumber(row)] = true end
    end
    t.eq(vim.fn.line("."), line, key)
    t.eq(#seen, 60, "every row")
    seen = {}
  end
  vim.cmd("Read")
end)
