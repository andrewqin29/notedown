-- :export: the page it prints (export.lua) and the box (export_box.lua). Printing needs
-- Chrome, so what's here stops before it.
local t = require("tests.t")
local box = require("notedown.export_box")
local export = require("notedown.export")

-- The page's body, with every formula and picture made.
local function page(lines)
  local buf = t.open(lines)
  local html = export.html(buf, function() return { path = "/tmp/x.svg", width = 10, height = 15 } end)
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
end)

t.test("what can't be made is as typed", function()
  local buf = t.open({ ">> latex", "\\oops", "<<" })
  local html = export.html(buf, function() return { problem = "no" } end)
  has(html, "&gt;&gt; latex\n\\oops\n&lt;&lt;</pre>")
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
  local save, missing, saved = export.save, export.missing, {}
  export.save = function(_, path, theme) saved[#saved + 1] = { path, theme and theme.name } end
  export.missing = function() end
  box.open()
  t.wait(50)
  local ok, err = pcall(fn, folder, saved)
  if vim.bo.filetype == "notedown_export" then t.keys("<Esc>") end
  export.save, export.missing = save, missing
  if not ok then error(err, 0) end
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

t.test("the colors chosen are kept for the next time", function()
  opened(function(_, saved)
    t.keys("<Down><CR>")
    t.eq(saved[1][2], nil)
  end)
  opened(function(_, saved)
    t.keys("<CR>")
    t.eq({ #saved, saved[1][2] }, { 1, nil })
  end)
  opened(function(_, saved)
    t.keys("<Up><CR>")
    t.eq(saved[1][2], "Print")
  end)
end)

t.test(":export opens it, and Esc closes it", function()
  t.open({ "hello" })
  local missing = export.missing
  export.missing = function() end
  t.keys(":export<CR>")
  t.eq(vim.bo.filetype, "notedown_export")
  t.keys("<Esc>")
  t.eq(vim.bo.filetype, "notedown")
  export.missing = missing
end)

t.test("a drawing is made in the colors it's exported in, not the theme on", function()
  local convert = require("notedown.images.convert")
  local highlights, themes = require("notedown.highlights"), require("notedown.themes")
  local system, sources = vim.system, {}
  vim.system = function(command, _, done)
    if command[1] == "pdflatex" then sources[#sources + 1] = table.concat(vim.fn.readfile(command[#command]), "\n") end
    done({ code = 1, stdout = "", stderr = "" })
  end
  themes.set("winter")
  local print = dofile(t.root .. "/lua/notedown/themes/print.lua")
  coroutine.wrap(function()
    convert.original({ kind = "tikz", text = "\\node[fill=darkgray] {" .. vim.uv.hrtime() .. "};" },
      function(fn) highlights.with(print, fn) end)
  end)()
  t.wait(100)
  vim.system = system
  themes.set("default")
  t.eq(#sources, 1)
  has(sources[1], "\\color[HTML]{000000}")
  has(sources[1], "{darkgray}{HTML}{BFBFBF}")
end)

t.test("the box's cursor is dark on a light theme", function()
  local themes = require("notedown.themes")
  themes.set("print")
  local ok, err = pcall(opened, function() t.ok(vim.o.guicursor:find("a:NotedownCursor$"), "in the box") end)
  themes.set("default")
  t.settle()
  t.ok(not vim.o.guicursor:find("NotedownCursor"), "after")
  if not ok then error(err, 0) end
end)

t.test("export: lines across, comments left out, blocks in items", function()
  local buf = t.scratch({ "a", "***", "b <!-- no -->", "<!-- not", "this -->", "___", "- c", "  >> python", "  x = 1", "  <<" })
  local html = require("notedown.export").html(buf, function() end)
  t.eq(select(2, html:gsub("<hr", "")), 2)
  t.ok(not html:find("not", html:find("<body>"), true) and not html:find("%-%-&gt;"), html)
  t.ok(html:find('<div style="margin%-left:3.0em"><div class="codeblock">'), html)
end)
