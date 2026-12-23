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

t.test("code is the note's own text, its << shown while the cursor rests on it", function()
  t.open({ ">> python", "x = 1", "<<", "text" })
  local rendered = { "  python · shift+enter to run", "x = 1", "text" }
  t.eq(t.body(), rendered)
  t.rest(2)
  t.eq(t.body(), rendered, "in the code")
  t.rest(3)
  t.eq(t.body(), { "  python · shift+enter to run", "x = 1", "<<", "text" }, "on the <<")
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

t.test("--text-- is struck through", function()
  local markdown = require("notedown.markdown")
  local function struck(text)
    return vim.tbl_map(function(s) return text:sub(s[1], s[2] - 1) end, markdown.strikes(text))
  end
  t.eq(struck("a --b-- and --c d-- e"), { "--b--", "--c d--" })
  t.eq(struck("x -- y -- z, --help, a --- b ---, --x-- --- y"), { "--x--" })
  t.eq(struck("--a\nb--"), {})
  local buf = t.open({ "Some --struck-- text", "`--code--`" })
  t.cursor(2)
  t.eq(t.body()[1], "Some struck text")
  t.ok(table.concat(t.marks(buf), "\n"):find("NotedownStrikethrough", 1, true))
  t.cursor(1)
  t.eq(t.body()[2], "--code--")
end)

t.test("marks on the line after a block's <<, which markdown reads as one paragraph", function()
  t.open({ ">> boxed", "x", "<<", "--struck-- and ==marked==", "" })
  t.cursor(5)
  t.eq(t.body()[4], "struck and marked")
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

t.test("a heading in a box: its text in the heading's color, no bar", function()
  local buf = t.open({ ">> boxed", "## A heading", "<<" })
  local marks = table.concat(t.marks(buf), "\n")
  t.ok(marks:find("hl NotedownH2", 1, true), marks)
  t.ok(not marks:find("line_hl", 1, true), marks)
end)

-- The colors a cell of the screen is drawn in, as { text, background }.
local function colors(text)
  for row, line in ipairs(t.screen()) do
    local at = line:find(text, 1, true)
    if at then
      local col = vim.api.nvim_strwidth(line:sub(1, at - 1))
      local attrs = vim.api.nvim__inspect_cell(1, row - 1, col)[2]
      if attrs.reverse then return { attrs.background, attrs.foreground } end
      return { attrs.foreground, attrs.background }
    end
  end
end

t.test("in a callout: ==highlights== stand out, and bullets are on its tint", function()
  local scheme, background, termguicolors = vim.g.colors_name or "default", vim.o.background, vim.o.termguicolors
  vim.o.termguicolors = true
  for _, case in ipairs({ { "dark", 0xffd700 }, { "light", 0x7a5c00 } }) do
    vim.o.background = case[1]
    vim.cmd.colorscheme("default")
    vim.api.nvim_set_hl(0, "Normal", case[1] == "dark" and { fg = 0xcccccc, bg = 0x101010 } or { fg = 0x202020, bg = 0xf0f0f0 })
    require("notedown.highlights").define()
    t.open({ "==outside==", "", ">> note", "some ==marked== text", "", "1. first", "- second", "", "> quote", "<<" })
    local tint = vim.api.nvim_get_hl(0, { name = "NotedownNoteBg" }).bg
    t.eq(colors("outside"), { 0x000000, 0xffd700 }, case[1] .. ", outside")
    t.eq(colors("marked"), { tint, case[2] }, case[1] .. ", in the callout")
    t.eq(colors("1. first")[2], tint, case[1] .. ", list number")
    t.eq(colors("\u{f444} second")[2], tint, case[1] .. ", bullet")
    t.eq(colors("▋ quote")[2], tint, case[1] .. ", quote bar")
  end
  vim.o.background, vim.o.termguicolors = background, termguicolors
  vim.cmd.colorscheme(scheme)
end)

t.test("a strip of a callout's tint under it, on a blank line only", function()
  t.open({ ">> note", "a", "<<", "", ">> tip", "b", "<<", "text" })
  local strip = ("▔"):rep(vim.o.columns)
  t.eq(t.body(), { "▋ 󰋽 Note", "▋ a", strip, "▋ 󰌶 Tip", "▋ b", "text" })
  t.rest(3)
  t.eq(vim.list_slice(t.body(), 2, 4), { "▋ a", "<<", "" }, "on the <<")
  t.cursor(4)
  t.eq(t.body()[3], strip, "on the blank line")
end)

-- A note as if an image showed on its row 1 (from 0), the cursor put there. (The
-- tests' terminal has no images.)
local function on_image()
  local images = require("notedown.images")
  local shown_at = images.shown_at
  images.shown_at = function(_, row) return row == 1 end
  t.open({ "a -- b", "c -- d", "e -- f" })
  t.cursor(2)
  images.shown_at = shown_at
end

t.test("a line with an image stays rendered until the cursor rests on it", function()
  on_image()
  t.eq(t.body()[2], "c —— d", "passing")
  t.eq(vim.wo.concealcursor, "nc")
  t.wait(300)
  t.eq(t.body()[2], "c -- d", "resting")
  t.eq(vim.wo.concealcursor, "")
end)

t.test("leaving a line with an image shows the next one as typed at once", function()
  on_image()
  t.cursor(3)
  t.eq(vim.list_slice(t.body(), 2, 3), { "c —— d", "e -- f" })
  t.eq(vim.wo.concealcursor, "")
end)

t.test("on a video <Space> plays it, elsewhere it's what it was", function()
  local images, video = require("notedown.images"), require("notedown.images.video")
  local video_at, toggle, toggled = images.video_at, video.toggle, {}
  images.video_at = function(_, row) return row == 1 and "a video" or nil end
  video.toggle = function(image) toggled[#toggled + 1] = image end
  t.open({ "a -- b", "c -- d", "e -- f" })
  vim.keymap.set("n", "<Space>", "<Cmd>let g:spaced = 1<CR>", { buffer = true })
  t.rest(2)
  t.keys(" ")
  t.eq(toggled, { "a video" })
  t.eq(vim.g.spaced, nil)
  t.cursor(3)
  t.keys(" ")
  t.eq({ #toggled, vim.g.spaced }, { 1, 1 }, "off it")
  images.video_at, video.toggle, vim.g.spaced = video_at, toggle, nil
end)

t.test("code without a parser is colored by nvim's syntax file", function()
  local function groups(tag, line)
    local blocks = require("notedown.blocks")
    local buf, list = t.scratch({ ">> " .. tag, line, "<<" }), {}
    blocks.marks(buf, blocks.scan(buf), function(row, col, _, opts)
      if row == 1 and opts.hl_group then list[#list + 1] = { line:sub(col + 1, opts.end_col), opts.hl_group } end
    end)
    return list
  end
  t.eq(groups("haskell", "-- hi"), { { "-- hi", "Comment" } })
  t.eq(groups("lua", "return")[1][2]:sub(1, 9), "@keyword.")
  t.eq(groups("text", "if x then"), {})
end)

t.test("insert mode shows a line with an image as typed at once", function()
  on_image()
  t.keys("i")
  t.eq(t.body()[2], "c -- d")
  t.keys("<Esc>")
end)

t.test("the << of code or a callout stays hidden until the cursor rests on it", function()
  for _, tag in ipairs({ ">> python", ">> note" }) do
    t.open({ tag, "a", "<<", "text" })
    local rendered = t.body()
    t.cursor(3)
    t.eq(t.body(), rendered, tag .. ", passing")
    t.wait(300)
    t.ok(vim.tbl_contains(t.body(), "<<"), tag .. ", resting")
  end
end)

t.test("visual mode shows the note as typed, with the window's own options", function()
  local buf = t.open({ "# Title" })
  t.eq(vim.wo.conceallevel, 3)
  t.keys("v")
  t.settle()
  t.eq(#t.marks(buf), 0, "marks")
  t.eq(vim.wo.conceallevel, 0)
  t.keys("<Esc>")
  t.settle()
  t.ok(#t.marks(buf) > 0, "marks back")
  t.eq(vim.wo.conceallevel, 3)
end)

t.test("in visual and select mode no images show, and the cursor's line stays where it is", function()
  local render = require("notedown.render")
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

t.test("insert mode: a heading isn't part of the paragraph under it", function()
  t.open({ "### Heading", "a -- b" })
  t.cursor(2)
  typed("i")
  t.eq(vim.list_slice(t.body(), 1, 2), { "Heading", "a -- b" })
  typed("<Esc>")
end)

t.test("insert mode: lines typed at the block's end are in it too", function()
  t.open({ "a -- b", "", "# Next" })
  t.cursor(1)
  typed("A<CR>c -- d<CR>e")
  t.eq(vim.list_slice(t.body(), 1, 5), { "a -- b", "c -- d", "e", "", "Next" })
  typed("<Esc>")
end)

t.test("insert mode: a >> block shows as typed, keeping its tint", function()
  local buf = t.open({ ">> note", "x", "<<" })
  t.cursor(2)
  typed("i")
  t.eq(vim.list_slice(t.body(), 1, 3), { ">> note", "▋ x", "<<" })
  t.ok(table.concat(t.marks(buf), "\n"):find("line_hl NotedownNoteBg", 1, true))
  typed("<Esc>")
end)

t.test("insert mode: moving out of the block starts another", function()
  t.open({ "a -- b", "", "c -- d" })
  t.cursor(1)
  typed("i")
  typed("<Down><Down>")
  t.eq(vim.list_slice(t.body(), 1, 3), { "a —— b", "", "c -- d" })
  typed("<Esc>")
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

t.test("raw reading mode renders nothing, with the window's own options", function()
  local buf = t.open({ "# Title", "- item" })
  render.raw(buf, true)
  t.settle()
  t.eq(#t.marks(buf), 0)
  t.eq(vim.list_slice(t.body(), 1, 2), { "# Title", "- item" })
  t.eq(vim.wo.conceallevel, 0)
  t.ok(not render.shows(buf), "no images")
  render.raw(buf, false)
  t.settle()
  t.eq(t.body()[1], "Title")
  t.ok(render.shows(buf), "images")
end)

t.test("only notes' files: not other buffers with the filetype", function()
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_set_current_buf(buf)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "# Title", "" })
  vim.bo[buf].filetype = "notedown"
  t.settle()
  t.eq(#t.marks(buf), 0)
  t.eq(vim.wo.winbar, "", "no breadcrumb")
  t.eq(t.screen()[1], "# Title")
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

t.test("diff windows show the note as typed", function()
  local buf = t.open({ "# Title" })
  vim.cmd("diffthis")
  t.cursor(1)
  t.eq(#t.marks(buf), 0)
end)

t.test("a note opened again after its buffer is gone renders", function()
  t.open({ "# Title" })
  local path = vim.api.nvim_buf_get_name(0)
  vim.cmd("bwipeout!")
  vim.cmd.edit(path)
  t.cursor(2)
  t.eq(t.body()[1], "Title")
end)

t.test("`code` in a callout is on the callout's own color for it, and as typed in insert mode", function()
  local buf = t.open({ "`out`", ">> note", "a `b c/d` e", "<<", ">> warning", "`x`", "<<" })
  local function code()
    local out = {}
    for _, m in ipairs(vim.api.nvim_buf_get_extmarks(buf, vim.api.nvim_get_namespaces().notedown, 0, -1, { details = true })) do
      local chunk = m[4].virt_text and m[4].virt_text[1]
      if chunk and tostring(chunk[2]):find("Code$") then out[#out + 1] = { m[2], m[3], chunk[1], chunk[2] } end
    end
    return out
  end
  local all = { { 2, 3, "b ", "NotedownNoteCode" }, { 2, 5, "c/", "NotedownNoteCode" }, { 2, 7, "d", "NotedownNoteCode" },
    { 5, 1, "x", "NotedownWarningCode" } }
  t.eq(code(), all)
  t.cursor(3)
  t.eq(#code(), 4, "with the cursor on it")
  t.keys("i")
  t.settle()
  t.eq(#code(), 1, "in insert mode")
  t.keys("<Esc>")
end)

t.test("math in a heading's text is left as typed", function()
  local buf = t.open({ "## *Maps* $a_1 * b * c$ and `x` -- $__$" })
  t.eq(require("notedown.headings").list(buf)[1].text, "Maps $a_1 * b * c$ and x — $__$")
end)

t.test("==text== only with its marks against it", function()
  t.open({ "if a == b and c == d, a==b and c==d, ==yes==" })
  t.eq(t.body()[1], "if a == b and c == d, a==b and c==d, yes")
end)

t.test("a callout's title shows its marks as they are in text", function()
  t.open({ ">> note A *bold* `code` title", "x", "<<" })
  t.ok(t.body()[1]:find("A bold code title", 1, true), t.body()[1])
end)
