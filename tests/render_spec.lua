-- Drawing notes (render.lua, markdown.lua, blocks.lua): snapshots of the
-- fixtures in tests/fixtures as drawn, and how the drawing follows the
-- cursor, the mode and the window.
local t = require("tests.t")
local render = require("notedown.render")

local DOT = "\u{f444}" -- the first level's bullet

local function fixture(name)
  return vim.fn.readfile(t.root .. "/tests/fixtures/" .. name .. ".nd")
end

local function drawn(buf)
  return table.concat(t.body(), "\n") .. "\n\n-- marks\n" .. table.concat(t.marks(buf), "\n")
end

for _, name in ipairs({ "markdown", "blocks", "prose" }) do
  t.test("snapshot: " .. name, function()
    vim.o.lines = 100
    local buf = t.open(fixture(name), name)
    t.snapshot(name, drawn(buf))
  end)
end

t.test("snapshot: blocks in a 40-column window", function()
  vim.o.lines = 100
  local buf = t.open(fixture("blocks"), "blocks")
  vim.cmd("vsplit")
  vim.cmd("vertical resize 40")
  t.settle()
  t.snapshot("blocks-narrow", table.concat(vim.tbl_map(function(line)
    return (vim.fn.strcharpart(line, 0, 40):gsub("%s+$", ""))
  end, t.body()), "\n") .. "\n\n-- marks\n" .. table.concat(t.marks(buf), "\n"))
end)

t.test("the cursor's line shows as typed", function()
  t.open({ "# Title", "- item", "> quote" })
  t.cursor(2)
  -- (the list's indent isn't the item's text, and stays)
  t.eq(vim.list_slice(t.body(), 1, 3), { "Title", "  - item", "▋ quote" })
  t.cursor(3)
  t.eq(vim.list_slice(t.body(), 1, 3), { "Title", "  " .. DOT .. " item", "> quote" })
end)

t.test("code is highlighted as its language, and none of it as markdown", function()
  local code = { "# define A", "int *a* = b[i](c), **d**, `e`;", "", "- x[y] <b>", "===", "<<" }
  local buf = t.open(vim.list_extend({ "x[i](y) *b*", "", ">> c" }, vim.list_extend(vim.deepcopy(code), { "*after*" })))
  t.eq(vim.list_slice(t.body(), 4, 8), vim.list_slice(code, 1, 5), "nothing hidden")
  t.eq(t.body()[1], "xi b", "markdown outside")
  t.eq(t.body()[9], "after", "markdown after")
  t.ok(table.concat(t.marks(buf), "\n"):find("4:0  to 4:3  hl @type.builtin.c", 1, true))
  for row = 3, 7 do
    for col = 0, #code[row - 2] - 1 do
      t.eq(vim.tbl_filter(function(c) return c.capture:find("^markup") end,
        vim.treesitter.get_captures_at_pos(buf, row, col)), {}, row .. ":" .. col)
    end
  end
end)

t.test("a box stays square around formatted text, and with the cursor in it", function()
  t.open({ ">> boxed", "A *Tour* of _Systems_", "## A heading", "`code` and ==marked==", "<<" })
  local box = {
    "┌───────────────────────┐",
    "│ A Tour of Systems     │",
    "│ A heading             │",
    "│ code and marked       │",
    "└───────────────────────┘",
  }
  t.eq(vim.list_slice(t.body(), 1, 5), box)
  t.cursor(2)
  box[2] = "│ A *Tour* of _Systems_ │"
  t.eq(vim.list_slice(t.body(), 1, 5), box)
end)

-- (the tests' terminal has no images)
t.test("a line with an image stays rendered until the cursor rests on it", function()
  local images = require("notedown.images")
  t.open({ "a -- b", "c -- d", "e -- f" })
  t.with({ { images, "shown_at", function(_, row) return row == 1 end } }, t.cursor, 2)
  t.eq(t.body()[2], "c —— d", "passing")
  t.eq(vim.wo.concealcursor, "nc")
  t.wait(300)
  t.eq(t.body()[2], "c -- d", "resting")
  t.eq(vim.wo.concealcursor, "")
end)

t.test("on a video <Space> plays it, elsewhere it's what it was", function()
  local images, video, toggled = require("notedown.images"), require("notedown.images.video"), {}
  t.open({ "a -- b", "c -- d", "e -- f" })
  vim.keymap.set("n", "<Space>", "<Cmd>let g:spaced = 1<CR>", { buffer = true })
  t.with({
    { images, "video_at", function(_, row) return row == 1 and "a video" or nil end },
    { video, "toggle", function(image) toggled[#toggled + 1] = image end },
  }, function()
    t.rest(2)
    t.keys(" ")
    t.eq({ toggled, vim.g.spaced }, { { "a video" } })
    t.cursor(3)
    t.keys(" ")
    t.eq({ #toggled, vim.g.spaced }, { 1, 1 }, "off it")
  end)
  vim.g.spaced = nil
end)

t.test("in visual and select mode no images show, and the cursor's line stays where it is", function()
  local note = {}
  for i = 1, 30 do vim.list_extend(note, { ">> theorem T" .. i, "text", "<<", "" }) end
  local buf = t.open(note)
  for _, keys in ipairs({ "v", "V", "<C-v>", "gh" }) do
    vim.api.nvim_win_set_cursor(0, { 60, 0 })
    vim.cmd("normal! zz")
    t.settle()
    local row, height = vim.fn.winline(), vim.api.nvim_win_text_height(0, {}).all
    t.ok(render.shows(buf))
    t.keys(keys)
    t.settle()
    t.ok(not render.shows(buf), keys)
    t.ok(vim.api.nvim_win_text_height(0, {}).all ~= height, "the note is another height")
    t.eq(vim.fn.winline(), row, keys)
    t.keys("<Esc>")
    t.settle()
    t.ok(render.shows(buf), "after " .. keys)
    t.eq(vim.fn.winline(), row, "after " .. keys)
  end
end)

-- (insert mode draws at most every 300 ms)
local function typed(keys)
  t.keys(keys)
  t.wait(400)
end

t.test("insert mode: the block being edited shows as typed, the rest rendered", function()
  t.open({ "# Title", "", "a -- b", "c -- d", "", "> quote" })
  t.cursor(3)
  typed("i")
  t.eq(vim.list_slice(t.body(), 1, 6), { "Title", "", "a -- b", "c -- d", "", "▋ quote" })
  t.eq(vim.wo.conceallevel, 3)
  typed("<Esc>")
  t.eq(vim.list_slice(t.body(), 3, 4), { "a -- b", "c —— d" })
end)

t.test(":Notedown turns rendering off and on", function()
  local buf = t.open({ "# Title" })
  vim.cmd("Notedown")
  t.settle()
  t.eq(#t.marks(buf), 0)
  t.eq(t.body()[1], "# Title")
  vim.cmd("Notedown")
  t.settle()
  t.eq(t.body()[1], "Title")
end)

t.test("reading mode renders the cursor's line too", function()
  local buf = t.open({ "# Title", "- item" })
  t.cursor(2)
  render.everywhere(buf, true)
  t.settle()
  t.eq(t.body()[2], "  " .. DOT .. " item")
  t.eq(vim.wo.concealcursor, "nc")
  render.everywhere(buf, false)
  t.settle()
  t.eq(t.body()[2], "  - item")
  t.eq(vim.wo.concealcursor, "")
end)

t.test("a change is drawn, the last of several quick ones too", function()
  local buf = t.open({ "# Title" })
  for i = 1, 5 do
    vim.api.nvim_buf_set_lines(buf, i, i, false, { "- item " .. i })
    vim.api.nvim_exec_autocmds("TextChanged", { buffer = buf })
  end
  vim.api.nvim_win_set_cursor(0, { 7, 0 })
  t.settle()
  local items = {}
  for i = 1, 5 do items[i] = "  " .. DOT .. " item " .. i end
  t.eq(vim.list_slice(t.body(), 2, 6), items)
end)
