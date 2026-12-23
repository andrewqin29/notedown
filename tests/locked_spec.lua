-- Outputs that can't be edited (locked.lua).
local t = require("tests.t")

local NOTE = { "above", ">> sh", "echo a", "<<", ">> output", "a", "b", "c", "<<", "below", "end" }
local function lines() return vim.list_slice(vim.api.nvim_buf_get_lines(0, 0, -1, false), 1, vim.api.nvim_buf_line_count(0) - 1) end

-- The note after the keys, pressed on the line and column.
local function after(keys, line, col, note)
  t.open(note or NOTE)
  vim.api.nvim_win_set_cursor(0, { line, col or 0 })
  t.keys(keys)
  t.eq(vim.fn.mode(), "n", keys)
  return lines()
end

local function without(first, last)
  local out = vim.deepcopy(NOTE)
  for _ = first, last do table.remove(out, first) end
  return out
end

t.test("keys that change text do nothing in an output", function()
  for line = 5, 9 do
    for _, keys in ipairs({ "x", "ihello<Esc>", "Ahello<Esc>", "ccx<Esc>", "D", "rz", "~", "yyp" }) do
      if not (line == 9 and keys == "yyp") then t.eq(after(keys, line), NOTE, keys .. " on " .. line) end
    end
  end
  for _, keys in ipairs({ "dd", "2dd", "J", "Vjd", "ox<Esc>", "Ox<Esc>", ">>", "ggyyjjjjjp" }) do t.eq(after(keys, 6), NOTE, keys) end
  t.eq(after("dd", 9), NOTE, "its <<")
  t.eq(after("J", 9), NOTE, "its << and the line below")
  t.eq(after("J", 4), NOTE, "the code's << and its >>")
end)

t.test("an output can be deleted whole", function()
  t.eq(after("dd", 5), without(5, 9), "by its >> line")
  t.eq(after("V4jd", 5), without(5, 9))
  t.eq(after("Vggd", 9), without(1, 9), "with what's above")
  t.eq(after("dG", 2), {}, "to the end") -- (all but "above", now the last)
  t.eq(after("ggdGihi<Esc>", 1), {}, "all of it")
end)

t.test("a change to an output and to more is only made to the rest", function()
  t.eq(after("Vjjjd", 3), { "above", ">> sh", ">> output", "a", "b", "c", "<<", "below", "end" })
  t.eq(after("Vjjd", 8), without(10, 10))
  -- (straight down on the screen, where an output is two columns in)
  t.eq(after("v3jd", 7), { "above", ">> sh", "echo a", "<<", ">> output", "a", "b", "c", "<<", "ow", "end" })
  t.open(NOTE)
  vim.cmd("%s/[ae]/X/e")
  t.settle()
  t.eq(lines(), { "Xbove", ">> sh", "Xcho a", "<<", ">> output", "a", "b", "c", "<<", "bXlow", "Xnd" })
  vim.cmd("%s/$/!/")
  t.settle()
  t.eq(vim.list_slice(lines(), 5, 9), vim.list_slice(NOTE, 5, 9))
end)

t.test("around an output the note is as ever", function()
  t.eq(after("onew<Esc>", 9)[10], "new")
  t.eq(after("Onew<Esc>", 5)[5], "new")
  t.eq(after("oline<CR>two<Esc>", 1)[3], "two")
  -- (and it's still locked after moving)
  t.keys("8Gx")
  t.eq(lines()[8], "a")
  t.keys("3Gdd")
  t.eq(lines()[7], "a")
end)

t.test("undo brings back what an output was, and then it's locked again", function()
  t.open(NOTE)
  vim.api.nvim_win_set_cursor(0, { 5, 0 })
  t.keys("dd")
  t.keys("u")
  t.eq(lines(), NOTE)
  t.keys("6Gx")
  t.eq(lines(), NOTE)
  t.keys("<C-r>")
  t.eq(lines(), NOTE, "redo")
  t.open({ ">> sh", "echo a", "<<" })
  vim.api.nvim_win_set_cursor(0, { 2, 0 })
  t.keys("<S-CR>")
  t.wait(400)
  t.eq(lines()[5], "a")
  t.keys("5Gx")
  t.eq(lines()[5], "a", "new from a run")
  t.keys("2GAb<Esc>")
  t.keys("<S-CR>")
  t.wait(400)
  t.eq(lines()[5], "ab")
  t.keys("u")
  t.eq(lines()[5], "a", "the run undone")
end)

t.test("an output of nothing is text like any other, and :raw locks too", function()
  t.eq(after("x", 2, 0, { ">> output", "abc", "<<" })[2], "bc")
  t.eq(after("x", 5, 0, { ">> json", "{}", "<<", ">> output", "abc", "<<" })[5], "bc")
  t.open(NOTE)
  vim.cmd("Raw")
  t.keys("6Gx")
  t.eq(lines(), NOTE)
  t.keys("1Gx")
  t.eq(lines()[1], "bove")
  vim.cmd("Raw")
end)
