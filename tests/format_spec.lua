-- gq (format.lua): text wrapped, and what isn't text left alone.
local t = require("tests.t")

local function wrapped(lines, row, keys)
  local buf = t.open(lines)
  vim.api.nvim_win_set_cursor(0, { row, 0 })
  t.keys(keys)
  return vim.list_slice(vim.api.nvim_buf_get_lines(buf, 0, -1, false), 1)
end

local LONG = ("word "):rep(20):sub(1, -2)

t.test("gq: a block's lines join, not its >> and <<", function()
  t.eq(vim.list_slice(wrapped({ ">> note", "a", "b", "<<" }, 2, "gqap"), 1, 3), { ">> note", "a b", "<<" })
end)

t.test("gq: an item's lines go under its text", function()
  local got = wrapped({ "1. " .. LONG, "- " .. LONG }, 1, "gqap")
  t.ok(got[2]:find("^   %S"), got[2])
  t.ok(got[4]:find("^  %S"), got[4])
end)

t.test("gq: code, tables, headings and footnotes stay", function()
  local lines = { "# A", "x[^a]", "| a | b |", "|--|--|", "| 1 | 2 |", ">> python", "a = 1", "b = 2", "<<", "", "[^a]: Ay,",
    "  more.", "" }
  t.eq(vim.list_slice(wrapped(lines, 1, "gqG"), 1, #lines), lines)
end)
