-- Folding (folds.lua): what folds, how it shows, and the folds kept through changes.
local t = require("tests.t")
local folds = require("notedown.folds")

local NOTE = { "# 1 Groups", "text", "", "## 1.1 Cosets", "body", ">> theorem Lagrange", "says", "<<", ">> proof", "one",
  "two", "<<", "", "## 1.2 More", "more", "", "# 2 Rings", "rings" }

-- The closed folds in the window, { first, last } lines.
local function closed()
  local out, line = {}, 1
  while line <= vim.fn.line("$") do
    local last = vim.fn.foldclosedend(line)
    if last ~= -1 then out[#out + 1] = { line, last } end
    line = math.max(line, last) + 1
  end
  return out
end

local function ranges(lines)
  return vim.tbl_map(function(fold) return { fold.first + 1, fold.last + 1, fold.count } end, folds.list(t.scratch(lines)))
end

local function at(line, keys)
  vim.api.nvim_win_set_cursor(0, { line, 0 })
  t.keys(keys)
end

t.test("proofs and examples fold, and nothing else", function()
  t.eq(ranges(NOTE), { { 9, 12, 2 } })
  t.eq(ranges({ ">> proof", "x" }), {}, "without its <<")
  t.eq(ranges({ ">> example", "x", "<<", ">> theorem A", "x", "<<", ">> lemma", "x", "<<", ">> note", "x", "<<" }), { { 1, 3, 1 } })
  t.eq(ranges({ ">> proof", ">> example", "x", "<<", "<<" }), { { 1, 5, 3 }, { 2, 4, 1 } }, "one in another")
end)

t.test("a note opens unfolded; Enter folds and unfolds, and elsewhere is nvim's", function()
  t.open(NOTE)
  t.eq(closed(), {})
  at(9, "<CR>")
  t.eq(closed(), { { 9, 12 } })
  t.keys("<CR>")
  t.eq(closed(), {})
  for _, line in ipairs({ 4, 6, 7 }) do
    at(line, "<CR>")
    t.eq({ closed(), vim.fn.line(".") }, { {}, line + 1 }, "a heading, or a theorem")
  end
end)

t.test("Enter anywhere in a proof or an example folds it, but opens a link first", function()
  t.open({ "# A", ">> proof", "one", ">> latex", "x", "<<", "two", "<<", "", ">> example", "see [A](#A)", "", "<<", "end" })
  for _, line in ipairs({ 2, 3, 5, 7, 8 }) do
    at(line, "<CR>")
    t.eq(closed(), { { 2, 8 } }, "from line " .. line)
    t.keys("<CR>")
    t.eq({ closed(), vim.fn.line(".") }, { {}, line }, "and back")
  end
  vim.api.nvim_win_set_cursor(0, { 11, 5 })
  t.keys("<CR>")
  t.eq({ closed(), vim.fn.line(".") }, { {}, 1 }, "a link")
  at(12, "<CR>")
  t.eq(closed(), { { 10, 13 } })
end)

t.test("Enter folds with folds off in the config, or turned off with zi", function()
  vim.o.foldenable = false
  t.open(NOTE)
  at(10, "<CR>")
  t.eq(closed(), { { 9, 12 } })
  t.keys("<CR>")
  t.keys("zi")
  at(10, "<CR>")
  t.eq(closed(), { { 9, 12 } }, "after zi")
  vim.cmd("enew")
  t.eq(vim.wo.foldenable, false, "other files as they were")
  vim.o.foldenable = true
end)

t.test("a folded line has its text, how many lines, and a proof's end, under the cursor too", function()
  t.open(NOTE)
  at(9, "<CR>")
  local function line_with(text)
    return vim.iter(t.body()):find(function(line) return line:find(text, 1, true) end)
  end
  local line = line_with("Proof:")
  t.ok(line and line:find("Proof:%s+… 2 lines%s+□$"), tostring(line))
  t.keys("zo")
  t.wait(50)
  t.eq(line_with("… 2 lines"), nil, "gone with nvim's own keys")
end)

t.test("an example folds like a proof, without its end", function()
  t.open({ ">> theorem", "says", "<<", ">> example", "one", "two", "<<", "", "after" })
  at(4, "<CR>")
  t.eq(closed(), { { 4, 7 } })
  local screen = table.concat(t.body(), "\n")
  t.ok(screen:find("says\n▋ *\n▋ [^\n]*Example:%s+… 2 lines\n"), screen)
  at(2, "<CR>")
  t.eq(closed(), { { 4, 7 } }, "a theorem doesn't")
end)

t.test("what's after a block goes with it: a proof's end, its tint, and the space before a proof", function()
  local function screen() return table.concat(t.body(), "\n") end
  t.open({ "# A", ">> theorem", "says", "<<", ">> proof", "| a |", "|--|", "| b |", "<<", "", "after", "", "# B", ">> proof", "x", "<<", "", "# C" })
  local function count(text) return select(2, screen():gsub(text, "")) end
  t.eq(count("□"), 2)
  t.ok(screen():find("says\n▋ *\n▋ [^\n]*Proof:"), screen())
  at(5, "<CR>")
  t.eq(count("□"), 2, "one each")
  t.ok(screen():find("says\n▋ *\n▋ [^\n]*Proof:"), "a blank line stays before it: " .. screen())
  t.eq(count("▔\n"), 2)
end)

t.test("a fold in another keeps to itself", function()
  t.open({ ">> proof", "a", ">> example", "x", "<<", "b", "<<", "end" })
  at(4, "<CR>")
  t.eq(closed(), { { 3, 5 } })
  at(2, "<CR>")
  t.eq(closed(), { { 1, 7 } })
  t.keys("<CR>")
  t.eq(closed(), { { 3, 5 } }, "as it was")
end)

t.test("folds stay closed, and in place, through changes elsewhere", function()
  t.open(NOTE)
  at(9, "<CR>")
  at(2, "onew<CR>lines<Esc>")
  t.settle()
  t.eq(closed(), { { 11, 14 } }, "added above")
  at(2, "dd")
  t.settle()
  t.eq(closed(), { { 10, 13 } }, "removed above")
  t.keys("u")
  t.settle()
  t.eq(closed(), { { 11, 14 } }, "undone")
  -- A block made while typing folds nothing.
  at(2, "o>> proof<CR>x<CR><lt><lt><CR># New<Esc>")
  t.wait(400)
  t.eq(closed(), { { 15, 18 } })
  at(4, "<CR>")
  t.eq(closed(), { { 3, 5 }, { 15, 18 } }, "and can be folded")
end)

t.test("editing in a proof, its fold follows", function()
  t.open(NOTE)
  at(10, "oadded<Esc>")
  t.wait(400)
  at(10, "<CR>")
  t.eq(closed(), { { 9, 13 } })
end)

t.test("a search and a reference into a fold open it", function()
  t.open({ ">> proof", "one", ">> lemma Inner", "x", "<<", "<<", "", "by @inner" })
  at(1, "<CR>")
  vim.api.nvim_win_set_cursor(0, { 8, 4 })
  t.keys("<CR>")
  t.eq({ vim.fn.line("."), closed() }, { 3, {} })
  t.open(NOTE)
  at(9, "<CR>")
  at(1, "/two<CR>")
  t.eq({ vim.fn.line("."), closed() }, { 11, {} })
  at(9, "<CR>")
  at(18, "?two<CR>")
  t.eq({ vim.fn.line("."), closed() }, { 11, {} }, "backwards")
end)

t.test("other files keep nvim's fold settings", function()
  vim.o.foldmethod = "indent"
  t.open(NOTE)
  t.eq(vim.wo.foldmethod, "expr")
  vim.cmd("enew")
  t.eq({ vim.wo.foldmethod, vim.wo.foldexpr }, { "indent", "0" })
  vim.cmd("vnew")
  t.eq(vim.wo.foldmethod, "indent")
  vim.o.foldmethod = "manual"
end)

t.test("a note a session brings back has its folds as they were, and as notes show them", function()
  local note = { ">> proof", "a", "<<", "", ">> proof", "b", "<<", ">> sh", "x", "<<", ">> output" }
  for i = 1, 20 do note[#note + 1] = "line " .. i end
  vim.list_extend(note, { "<<", "text" })
  t.open(note)
  t.eq(vim.fn.foldclosed(11), 11, "a long output")
  for _, line in ipairs({ 11, 2 }) do
    vim.api.nvim_win_set_cursor(0, { line, 0 })
    t.keys("<CR>")
  end
  local function closed() return { vim.fn.foldclosed(1), vim.fn.foldclosed(5), vim.fn.foldclosed(11) } end
  t.eq(closed(), { 1, -1, -1 })
  local before, options, session = t.body(), vim.o.sessionoptions, vim.fn.tempname()
  vim.o.sessionoptions = "buffers,folds"
  vim.cmd("mksession " .. session)
  vim.cmd("silent only | enew | silent %bwipeout!")
  vim.cmd("silent source " .. session)
  t.settle()
  t.eq({ closed(), vim.wo.foldtext }, { { 1, -1, -1 }, "" })
  t.eq(t.body(), before)
  vim.o.sessionoptions = options
end)
