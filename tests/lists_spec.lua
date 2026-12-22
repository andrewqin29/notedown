local t = require("tests.t")

local function lines()
  local all = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  while all[#all] == "" do all[#all] = nil end
  return all
end

-- The note's lines after the keys, typed from insert mode at the end of the row.
local function typed(note, row, keys)
  t.open(note)
  vim.api.nvim_win_set_cursor(0, { row, 0 })
  t.keys("A")
  t.keys(keys)
  local out, cursor = lines(), vim.api.nvim_win_get_cursor(0)
  t.keys("<Esc>")
  return out, cursor
end

t.test("Enter starts the next item, at the same level", function()
  t.eq({ typed({ "- a" }, 1, "<CR>b") }, { { "- a", "- b" }, { 2, 3 } })
  t.eq(typed({ "- a", "  * b", "- c" }, 2, "<CR>x"), { "- a", "  * b", "  * x", "- c" })
  t.eq(typed({ "- [x] a" }, 1, "<CR>b"), { "- [x] a", "- [-] b" })
  t.eq(typed({ "[x] a" }, 1, "<CR>b"), { "[x] a", "[-] b" })
  t.eq(typed({ "- a", "  - b" }, 1, "<CR>x"), { "- a", "- x", "  - b" })
  t.eq(typed({ ">> note", "- a", "<<" }, 2, "<CR>b"), { ">> note", "- a", "- b", "<<" })
end)

t.test("Enter in the middle of an item splits it", function()
  local out, cursor = typed({ "- one two" }, 1, "<Left><Left><Left><CR>")
  t.eq({ out, cursor }, { { "- one", "- two" }, { 2, 2 } })
  t.eq(typed({ "- one two" }, 1, "<Left><Left><Left><Left><CR>"), { "- one", "- two" })
  t.eq(typed({ "- one" }, 1, "<Home><CR>"), { "", "- one" }, "before the bullet, a line")
end)

t.test("numbers count on, and those that don't stay", function()
  t.eq(typed({ "1. a", "2. b", "3. c" }, 1, "<CR>x"), { "1. a", "2. x", "3. b", "4. c" })
  t.eq(typed({ "3. a", "7. b", "12. c" }, 2, "<CR>x"), { "3. a", "7. b", "8. x", "12. c" })
  t.eq(typed({ "1. a", "1. b" }, 2, "<CR>x"), { "1. a", "1. b", "1. x" })
  t.eq(typed({ "8) a", "9) b", "   - c" }, 1, "<CR>x"), { "8) a", "9) x", "10) b", "    - c" }, "and what's under them")
end)

t.test("Enter in an empty item moves it out, then ends the list", function()
  local out, cursor = typed({ "- a", "  - b" }, 2, "<CR><CR>")
  t.eq({ out, cursor }, { { "- a", "  - b", "- " }, { 3, 2 } })
  t.eq(typed({ "- a", "  - b" }, 2, "<CR><CR><CR>text"), { "- a", "  - b", "", "text" })
  t.eq(typed({ "1. a", "2. b" }, 1, "<CR><CR>text"), { "1. a", "", "text", "", "3. b" })
  t.eq(typed({ ">> note", "- ", "<<" }, 2, "<CR>text"), { ">> note", "text", "<<" })
end)

t.test("Tab moves an item in, under the one before it", function()
  local out, cursor = typed({ "- a", "- b" }, 2, "<Tab>")
  t.eq({ out, cursor }, { { "- a", "  - b" }, { 2, 5 } })
  t.eq(typed({ "- a" }, 1, "<CR><Tab>b<CR>c<CR><Tab>d"), { "- a", "  - b", "  - c", "    - d" })
  t.eq(typed({ "- a", "- b" }, 2, "<Tab><Tab>"), { "- a", "  - b" }, "one level under it at most")
  t.eq(typed({ "- a" }, 1, "<Tab>"), { "- a" }, "the first has none")
  t.eq(typed({ "- a", "    - b", "- c" }, 3, "<Tab>"), { "- a", "    - b", "    - c" }, "beside what's there")
  t.eq(typed({ "- a", "- b", "  - c", "  more", "- d" }, 2, "<Tab>"), { "- a", "  - b", "    - c", "    more", "- d" }, "with what's in it")
  t.eq(typed({ "1. a", "2. b", "3. c" }, 2, "<Tab>"), { "1. a", "   1. b", "2. c" })
  t.eq(typed({ "1. a", "   - b", "2. c" }, 3, "<Tab>"), { "1. a", "   - b", "   - c" }, "the bullet of those there")
  t.eq(typed({ "[-] a", "[-] b" }, 2, "<Tab>"), { "[-] a", "  [-] b" })
end)

t.test("Shift-Tab moves an item out", function()
  local out, cursor = typed({ "- a", "  - b" }, 2, "<S-Tab>")
  t.eq({ out, cursor }, { { "- a", "- b" }, { 2, 3 } })
  t.eq(typed({ "- a" }, 1, "<S-Tab>"), { "- a" })
  t.eq(typed({ "- a", "  - b", "    - c", "  - d" }, 2, "<S-Tab>"), { "- a", "- b", "  - c", "  - d" })
  t.eq(typed({ "1. a", "   - b", "   - c", "2. d" }, 2, "<S-Tab>"), { "1. a", "2. b", "   - c", "3. d" })
  t.eq(typed({ "1. a", "   1. b", "   2. c" }, 2, "<S-Tab>"), { "1. a", "2. b", "   1. c" })
  local note = { "1. a", "2. b", "   - c", "3. d" }
  t.eq(typed(note, 2, "<Tab><S-Tab>"), note, "and back")
end)

t.test("the keys are nvim's outside lists, and in code", function()
  t.eq(typed({ "text" }, 1, "<CR>x"), { "text", "x" })
  t.eq(typed({ "text" }, 1, "<Tab>x"), { "text    x" })
  t.eq(typed({ "---" }, 1, "<CR>x"), { "---", "x" })
  t.eq(typed({ ">> python", "- a", "<<" }, 2, "<CR>x"), { ">> python", "- a", "x", "<<" })
  vim.keymap.set("i", "<CR>", function() return "<CR>mapped" end, { expr = true })
  t.eq({ typed({ "text" }, 1, "<CR>")[2], typed({ "- a" }, 1, "<CR>")[2] }, { "mapped", "- " }, "or what they were mapped to")
  vim.keymap.del("i", "<CR>")
end)

t.test("Tab in an item goes before a completion plugin's, which has it elsewhere", function()
  t.open({ "- a", "- b", "", "text", "", "- @c" })
  local ours = vim.fn.maparg("<Tab>", "i", false, true).rhs
  local menu = true
  -- (as blink.cmp does it, from InsertEnter, falling back to the mapping there was)
  vim.api.nvim_create_autocmd("InsertEnter", { buffer = 0, once = true, callback = function()
    vim.keymap.set("i", "<Tab>", function()
      if not menu then return vim.api.nvim_replace_termcodes(ours, true, true, true) end
      vim.schedule(function() vim.api.nvim_put({ "accepted" }, "c", false, true) end)
    end, { buffer = 0, expr = true, replace_keycodes = false })
  end })
  for _, row in ipairs({ 2, 4, 6 }) do
    vim.api.nvim_win_set_cursor(0, { row, 0 })
    t.keys("A")
    t.keys("<Tab>")
    t.keys("<Esc>")
  end
  t.eq(lines(), { "- a", "  - b", "", "textaccepted", "", "- @caccepted" })
  menu = false
  vim.api.nvim_win_set_cursor(0, { 4, 0 })
  t.keys("A<Tab>x<Esc>")
  t.eq(lines()[4], "textaccepted    x")
end)

t.test("o starts the next item, and . repeats it, after reading mode too", function()
  t.open({ "1. a", "2. b" })
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  t.keys("ox<Esc>")
  t.eq(lines(), { "1. a", "2. x", "3. b" })
  t.keys("u")
  t.eq(lines(), { "1. a", "2. b" })
  t.open({ "- a", "", "text" })
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  t.keys("ox<Esc>")
  t.keys(".")
  t.eq(lines(), { "- a", "- x", "- x", "", "text" })
  vim.api.nvim_win_set_cursor(0, { 5, 0 })
  t.keys("oy<Esc>")
  t.eq(lines()[6], "y")
end)
