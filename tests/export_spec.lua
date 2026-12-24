-- :export: the page it prints (export.lua) and the box (export_box.lua). Printing needs
-- Chrome, so what's here stops before it.
local t = require("tests.t")
local box = require("notedown.export_box")
local export = require("notedown.export")

-- The page's body, with every formula and picture made.
local function page(lines)
  local buf = t.open(lines)
  local html = export.html(export.read(buf), function() return { path = "/tmp/x.svg", width = 10, height = 15 } end)
  return html:match("<body>\n(.*)\n</body>")
end

local function has(html, text) t.ok(html:find(text, 1, true), "no " .. text .. " in " .. html) end

t.test("text is escaped, and marked up as the note shows it", function()
  local html = page({ "a <script> & *b* -- \"c\"" })
  has(html, "&lt;script&gt; &amp; ")
  has(html, 'font-weight:bold;">b</span>')
  has(html, "— “c”")
  t.ok(not html:find("*", 1, true), "no *")
end)

t.test("theorems are numbered, joined to their proofs and linked to", function()
  local html = page({ "# 3. Groups", "## 3.2 Orders", ">> theorem Lagrange", "x", "<<", ">> proof", "y", "<<", "", "By @lagrange." })
  has(html, '<div id="r2" class="callout followed"')
  has(html, '<span class="number">(3.2.1)</span>')
  has(html, '<span class="end">□</span></p>')
  has(html, '<a href="#r2">')
  has(html, "Theorem 3.2.1")
end)

t.test("lists, boxes and numbers", function()
  local html = page({ "- one", "  - two", "1. a", "1. b", "[x] done" })
  has(html, "●</span>")
  has(html, "○</span>")
  has(html, ">2.</span>")
  has(html, "✓")
end)

t.test("tables, footnotes, code and links", function()
  local html = page({ "| A | B |", "|--|--:|", "| 1 | 2 |", "", "text[^n] and [web](https://x.org)", "", ">> lua", "local x = '<'", "<<",
    "", "[^n]: why" })
  has(html, '<th style="text-align:right">B</th>')
  has(html, 'id="f1"')
  has(html, 'href="#f1"')
  has(html, 'href="https://x.org"')
  has(html, "&lt;")
  has(page({ "| A | B |", ":|--|--:|:", "| 1 | 2 |" }), '<table class="center">')
end)

t.test("drawings change color: their ink, and the rest to grays", function()
  local svg = 'fill="rgb(100%, 100%, 100%)" stroke="rgb(100%, 0%, 0%)"'
  t.eq(export.recolored(svg, 0xffffff, 0x000000, false, false), 'fill="#000000" stroke="rgb(100%, 0%, 0%)"')
  t.eq(export.recolored(svg, 0xffffff, 0x000000, true, true), 'fill="#000000" stroke="rgb(179,179,179)"')
end)

-- A note in a folder of its own with the box open, and what it saves in place of saving it.
local function opened(fn)
  t.open({ "hello" }, "notes")
  local folder = vim.fs.dirname(vim.api.nvim_buf_get_name(0))
  vim.fn.mkdir(folder .. "/week one", "p")
  vim.fn.mkdir(folder .. "/weeks", "p")
  vim.fn.writefile({}, folder .. "/old.pdf")
  local saved = {}
  local function save(_, path, theme) saved[#saved + 1] = { path, theme and theme.name } end
  t.with({ { export, "save", save }, { export, "missing", function() end } }, function()
    box.open()
    t.wait(50)
    fn(folder, saved)
    if vim.bo.filetype == "notedown_export" then t.keys("<Esc>") end
  end)
end

local function typed() return vim.api.nvim_get_current_line() end

t.test("the box starts at the note's name; Enter saves in Print, .pdf typed or not", function()
  opened(function(folder, saved)
    t.eq(vim.fs.normalize(typed()), folder .. "/notes")
    t.keys("-2.pdf")
    t.eq(vim.fs.normalize(typed()), folder .. "/notes-2")
    t.keys("<CR>")
    t.eq(saved, { { folder .. "/notes-2.pdf", "Print" } })
    t.eq(vim.bo.filetype, "notedown")
  end)
end)

t.test("Tab completes folders and PDFs, then goes through them", function()
  opened(function()
    t.keys("<C-u>we<Tab>")
    t.eq(typed(), "week")
    t.keys("<Tab>")
    t.eq(typed(), "week one/")
    t.keys("<Tab>")
    t.eq(typed(), "weeks/")
    t.keys("<C-u>ol<Tab>")
    t.eq(typed(), "old")
  end)
end)

t.test("Enter asks before replacing a PDF or making a folder", function()
  opened(function(folder, saved)
    t.keys("<C-u>old<CR>")
    t.eq(#saved, 0)
    t.keys("er<CR>")
    t.eq(saved[1][1], folder .. "/older.pdf")
  end)
  opened(function(folder, saved)
    t.keys("<C-u>old<CR><CR>")
    t.eq(saved[1][1], folder .. "/old.pdf")
  end)
  opened(function(folder, saved)
    t.keys("<C-u>new/a<CR>")
    t.eq({ #saved, vim.fn.isdirectory(folder .. "/new") }, { 0, 0 })
    t.keys("<CR>")
    t.eq({ #saved, vim.fn.isdirectory(folder .. "/new") }, { 1, 1 })
  end)
end)

t.test("a picture's caption is under it, and its formulas are found before they're made", function()
  local page = export.read(t.open({ ">> image", "a.png", "The set $G$", "<<" }))
  local wanted = {}
  export.html(page, function(source) wanted[#wanted + 1] = source.text or vim.fs.basename(source.path) end)
  t.ok(vim.list_contains(wanted, "G") and vim.list_contains(wanted, "a.png"), vim.inspect(wanted))
  local html = export.html(page, function() return { path = "/tmp/x.svg", width = 10, height = 15 } end)
  t.ok(html:find('class="display".-class="caption"[^>]*>The set <img'))
end)
