-- :autoindent (autoindent.lua), and how blocks.lua reads indented blocks: as if they weren't.
local t = require("tests.t")
local autoindent = require("notedown.autoindent")
local blocks = require("notedown.blocks")
local config = require("notedown.config")
local export = require("notedown.export")

local function lines() return vim.api.nvim_buf_get_lines(0, 0, -2, false) end -- without t.open's last one

local function indented(note)
  t.open(note)
  t.keys(":autoindent<CR>")
  return lines()
end

-- Runs fn with it on.
local function on(fn)
  config.set("autoindent", true)
  local ok, problem = pcall(fn)
  config.set("autoindent", false)
  if not ok then error(problem, 0) end
end

local PLAIN = { ">> note Title", "Some *bold* `code`, long enough to wrap around in a window that is eighty columns wide, twice at least, since it has so many words.", "",
  "- item", "  - sub", "  >> tip", "  > quote", "  <<", "", "| a | b |", "|--|--|", "| 1 | 2 |", ">> warning", "deep _one_", "",
  ">> python", "def f(x):", "    return x", "", "\tx", "<<", ">> output", "  spaces", "none", "<<", "<<", "<<", "",
  ">> title", "Big", ">> subtitle", "small", "<<", "<<", ">> boxed", "# head", "text", "<<", ">> latex", "x^2", "<<",
  "- item", "  >> sh", "  if a; then", "    b", "  fi", "  <<", "end" }

t.test("each block is two further in, and nothing else changes", function()
  local note = indented({ ">> note", "hello this is a note", ">> latex", "x^2", "<<", "<<" })
  t.eq(note, { ">> note", "  hello this is a note", "  >> latex", "    x^2", "  <<", "<<" })
  t.eq(indented(note), note, "again")
  t.eq(indented({ "- a", "  >> sh", "  b", "", "\tc", "  <<", ">> sh", "<<" }),
    { "- a", "  >> sh", "    b", "", "  \tc", "  <<", ">> sh", "<<" })
  local code = { "```", ">> note", "x", "<<", "```", ">> note", "no end" }
  t.eq(indented(code), code)
  -- The << is note's, so what's between them isn't code.
  local missing = { ">> python", "x", "", ">> note", "text", "<<" }
  t.eq(indented(missing), missing)
end)

t.test("an indented note looks the same, and so does its page", function()
  local function shown()
    require("notedown.render").everywhere(0, true)
    local screens = {}
    for line = 1, vim.api.nvim_buf_line_count(0), 12 do
      vim.fn.winrestview({ lnum = line, topline = line, topfill = 0 })
      t.settle()
      screens[#screens + 1] = t.body()
    end
    return screens, export.html(export.read(0), function() return { path = "/tmp/x.svg", width = 10, height = 15 } end)
  end
  t.open(PLAIN)
  local screens, page = shown()
  autoindent.format(vim.api.nvim_get_current_buf())
  t.settle()
  t.ok(lines()[17] == "      def f(x):", "it's indented")
  local screens_after, page_after = shown()
  for i, screen in ipairs(screens) do
    for row = 1, math.max(#screen, #screens_after[i]) do
      t.eq(screens_after[i][row], screen[row], ("screen %d, row %d"):format(i, row))
    end
  end
  t.eq(page_after, page)
end)

t.test("an edit that isn't indented doesn't change how the rest is read", function()
  t.open({ ">> python", "  if a:", "      b", "  c", "<<", ">> note", "  a", "  - b", "<<" })
  vim.api.nvim_buf_set_lines(0, 1, 1, false, { "pasted" })
  t.settle()
  vim.api.nvim_buf_set_lines(0, 7, 7, false, { "pasted" })
  t.keys(":autoindent<CR>")
  t.eq(lines(), { ">> python", "  pasted", "  if a:", "      b", "  c", "<<", ">> note", "  pasted", "  a", "  - b", "<<" })
  -- And taking the spaces off again does.
  local note = { ">> python", "if a:", "  b", "<<" }
  t.open(note)
  t.keys(":autoindent<CR>u")
  t.eq(blocks.scan(0).lines[3], "  b")
  t.eq(lines(), note)
end)

t.test(":autoindent on does it on each save, and is remembered", function()
  local note = { ">> note", "text", "<<" }
  t.open(note)
  vim.cmd("silent write")
  t.eq(lines(), note, "off at first")
  t.keys(":autoindent on<CR>")
  t.eq(config.read(table.concat(vim.fn.readfile(config.file()), "\n")).autoindent, true)
  vim.api.nvim_win_set_cursor(0, { 2, 2 })
  t.keys("ix<Esc>")
  vim.cmd("silent write")
  t.eq(lines(), { ">> note", "  texxt", "<<" })
  t.eq(vim.fn.readfile(vim.api.nvim_buf_get_name(0))[2], "  texxt")
  t.eq(vim.api.nvim_win_get_cursor(0), { 2, 4 }, "the cursor is on the same letter")
  t.keys("u")
  t.eq(lines(), note, "undone together")
  vim.cmd("silent write")
  t.eq(lines(), note, "so that it can be redone")
  t.keys(":autoindent off<CR>")
  t.eq(autoindent.on(), false)
end)

t.test("typing in indented blocks", function()
  on(function()
    t.open({ "" })
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    t.keys("i>> note<CR>- a<CR>")
    t.keys("b<CR><Tab>c<Esc>")
    t.eq(vim.list_slice(lines(), 1, 5), { ">> note", "  - a", "  - b", "    - c", "<<" })
    t.open({ "" })
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    t.keys("i>> python<CR>if a:<CR>")
    t.keys("b<Esc>")
    t.eq(vim.list_slice(lines(), 1, 4), { ">> python", "  if a:", "      b", "<<" })
  end)
end)

t.test("a new line starts at the block's indent, and saving doesn't move the others", function()
  local note = { ">> note", "  one", "  >> latex", "    x", "  <<", "  two", "<<" }
  local function typed(row, keys, at, new)
    t.open(note)
    vim.bo.indentexpr = "0" -- as another plugin's could be
    vim.api.nvim_win_set_cursor(0, { row, 0 })
    t.keys(keys .. "<Esc>")
    local want = vim.list_slice(note)
    for i, line in ipairs(new) do table.insert(want, at + i - 1, line) end
    t.eq(lines(), want, keys)
    vim.cmd("silent write")
    t.eq(lines(), want, keys .. ", saved")
  end
  on(function()
    typed(1, "A<CR>new", 2, { "  new" })
    typed(2, "A<CR>new<CR>more", 3, { "  new", "  more" })
    typed(2, "onew", 3, { "  new" })
    typed(2, "Onew", 2, { "  new" })
    typed(2, "A<CR><Tab>new", 3, { "    new" })
    typed(4, "A<CR>y", 5, { "    y" })
    typed(5, "A<CR>new", 6, { "  new" })
    typed(2, "A<CR>>> tip<CR>new", 3, { "  >> tip", "    new", "  <<" })
    -- Typed at the start of the line anyway: only that line moves.
    for _, row in ipairs({ 1, 2, 5 }) do
      t.open(note)
      vim.api.nvim_win_set_cursor(0, { row, 0 })
      t.keys("o<C-u>new<Esc>")
      vim.cmd("silent write")
      local want = vim.list_slice(note)
      table.insert(want, row + 1, "  new")
      t.eq(lines(), want, "after line " .. row)
    end
  end)
end)

t.test("code runs without the spaces, and its output gets them", function()
  t.open({ ">> note", "  >> sh", "    cat <<'X'", "      two", "    X", "  <<", "<<" })
  vim.api.nvim_win_set_cursor(0, { 3, 0 })
  t.keys("<S-CR>")
  for _ = 1, 100 do
    if #lines() > 7 then break end
    t.wait(20)
  end
  t.eq(vim.list_slice(lines(), 7), { "  >> output", "      two", "  <<", "<<" })
end)
