-- Tables (tables.lua).
local t = require("tests.t")
local tables = require("notedown.tables")
local blocks = require("notedown.blocks")

-- The screen with the note open and the cursor on its last line, a blank one.
local function shown(lines)
  t.open(lines)
  return t.body()
end

local GROUPS = { "Groups:", "", "| Group | Order | Abelian? |", "|--|--:|:-:|", "| *D₈* | 8 | no |", "| Z/6Z | 6 | yes |", "" }

t.test("a table is drawn, its columns as wide as what shows and aligned", function()
  t.eq(shown(GROUPS), {
    "Groups:",
    "",
    "┌───────┬───────┬──────────┐",
    "│ Group │ Order │ Abelian? │",
    "├───────┼───────┼──────────┤",
    "│ D₈    │     8 │    no    │",
    "│ Z/6Z  │     6 │   yes    │",
    "└───────┴───────┴──────────┘",
  })
end)

t.test("the row under the cursor shows as typed, and nothing else moves", function()
  t.open(GROUPS)
  local before = t.body()
  t.cursor(5)
  before[6] = "| *D₈* | 8 | no |"
  t.eq(t.body(), before)
end)

t.test("in insert mode the whole table shows as typed, between its borders", function()
  t.open(GROUPS)
  t.cursor(5)
  t.keys("A")
  t.settle()
  local body = t.body()
  t.eq({ body[4], body[5], body[7] }, { GROUPS[3], GROUPS[4], GROUPS[6] })
  t.eq(body[8], "└───────┴───────┴──────────┘")
  t.keys("<Esc>")
end)

t.test("cells hold formatting, links, footnotes, typography and \\|", function()
  local body = shown({ "| a |", "|--|", "| `x` ==y== --z-- |", "| [rings](r.nd) [^n] |", '| "q" a\\|b |', "", "[^n]: note" })
  local cells = table.concat(body, "\n")
  for _, text in ipairs({ "│ x y z ", "│ rings ¹ ", "│ “q” a|b " }) do t.ok(cells:find(text, 1, true), text .. "\n" .. cells) end
end)

t.test("a | in math isn't a column, and prices aren't math", function()
  local function cells(line)
    local scan = blocks.scan(t.scratch({ "| a | b |", "|--|--|", line }))
    local found = tables.find(scan)[1]
    return vim.tbl_map(function(c) return line:sub(c[1], c[2]) end, found.cells[2])
  end
  t.eq(cells("| $|G|$ | $|H| = 2$ |"), { "$|G|$", "$|H| = 2$" })
  t.eq(cells("| $5 | $6 |"), { "$5", "$6" })
  t.eq(cells("|$5|$6|"), { "$5", "$6" })
  t.eq(cells("a | b"), { "a", "b" })
  t.eq(cells("| | b |"), { "", "b" })
end)

t.test("rows with too few or too many cells", function()
  local body = shown({ "", "| a | b |", "|--|--|", "| 1 |", "| 1 | 2 | 3 |" })
  t.eq({ body[5], body[6] }, { "│ 1 │   │   │", "│ 1 │ 2 │ 3 │" })
end)

t.test("not tables: code, no second line, or one with other columns", function()
  for _, lines in ipairs({
    { ">> text", "| a |", "|--|", "<<" }, { "```", "| a |", "|--|", "```" }, { "| a |", "| b |" }, { "| a | b |", "|--|" },
    { "a | b", "---" },
  }) do
    t.eq(#tables.find(blocks.scan(t.scratch(lines))), 0, table.concat(lines, " / "))
  end
end)

t.test("a table in a callout is after its bar", function()
  local body = shown({ ">> note", "| a | b |", "|--|--|", "| 1 | 2 |", "<<" })
  t.eq({ body[2], body[3], body[5], body[6] }, { "▋ ┌───┬───┐", "▋ │ a │ b │", "▋ │ 1 │ 2 │", "▋ └───┴───┘" })
end)

local LONG = ("word "):rep(30) .. "end"

-- Every row of the table drawn once, in order, in lines that fit.
local function whole(body, count)
  local rows = vim.tbl_filter(function(line)
    return vim.list_contains({ "┌", "│", "├", "└" }, vim.fn.strcharpart(line, 0, 1))
  end, body)
  t.eq(#rows, count, table.concat(body, "\n"))
  for _, row in ipairs(rows) do t.eq(vim.api.nvim_strwidth(row), 80) end
  return rows
end

t.test("a table wider than the window has its widest column cut short, each row on one line", function()
  local body = shown({ "before", "", "| k | text |", "|--|--|", "| 1 | " .. LONG .. " |", "| 2 | short |", "| 3 | " .. LONG .. " |", "", "after" })
  local rows = whole(body, 7)
  t.ok(rows[4]:find("^│ 1 │ word .*… │$"), rows[4])
  t.ok(rows[5]:find("^│ 2 │ short"), rows[5])
  t.ok(rows[6]:find("^│ 3 │ word .*… │$"), rows[6])
  t.eq({ body[1], body[2], body[10], body[11] }, { "before", "", "", "after" })
end)

t.test("a long row shows whole with the cursor on it, the others around it", function()
  t.open({ "before", "", "| k | text |", "|--|--|", "| 1 | " .. LONG .. " |", "| 2 | " .. LONG .. " |", "| 3 | " .. LONG .. " |", "", "after" })
  t.rest(6)
  local text = table.concat(t.body(), "\n")
  t.ok(text:find("│ 1 │ word [^\n]*\n| 2 | word .*end |\n│ 3 │ word [^\n]*\n└"), text)
  t.cursor(9)
  whole(t.body(), 7)
end)

t.test("gj and gk pass each hidden row in one step", function()
  t.open({ "before", "", "| k | text |", "|--|--|", "| 1 | " .. LONG .. " |", "| 2 | " .. LONG .. " |", "| 3 | x |", "", "after" })
  require("notedown.render").everywhere(0, true)
  t.cursor(4)
  vim.api.nvim_win_set_cursor(0, { 4, 2 })
  local at = {}
  for _, key in ipairs({ "gj", "gj", "gj", "gk", "gk", "gk" }) do
    t.keys(key)
    at[#at + 1] = vim.fn.line(".")
  end
  t.eq(at, { 5, 6, 7, 6, 5, 4 })
  t.eq(vim.fn.col("."), 3)
  -- (going to its end isn't passing it)
  vim.api.nvim_win_set_cursor(0, { 5, 0 })
  t.keys("$")
  t.eq(vim.fn.line("."), 5)
end)

t.test("a table of only long lines", function()
  local long = { "| k | " .. LONG .. " |", "|--|" .. ("-"):rep(100) .. "|", "| 1 | " .. LONG .. " |" }
  whole(shown(vim.list_extend({ "before", "" }, long)), 5)
  -- (nothing blank around it: the first row's line stays)
  local tight = vim.list_extend({ "before" }, long)
  tight[#tight + 1] = ">> note"
  tight[#tight + 1] = "x"
  tight[#tight + 1] = "<<"
  whole(shown(tight), 5)
end)

t.test("a | in code is part of it", function()
  local found = tables.find(blocks.scan(t.scratch({ "| `a|b` | c |", "|--|--|" })))
  t.eq(found[1].cells[0], { { 3, 7 }, { 11, 11 } })
end)

t.test("a table ends at a list item, a heading or a quote", function()
  for _, line in ipairs({ "- a | b", "1. a | b", "# a | b", "> a | b" }) do
    local found = tables.find(blocks.scan(t.scratch({ "| a | b |", "|--|--|", "| 1 | 2 |", line })))
    t.eq(found[1].last, 2, line)
  end
end)
