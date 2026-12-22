-- Links (links.lua): finding them, what's dimmed, and Enter.
local t = require("tests.t")
local links = require("notedown.links")
local blocks = require("notedown.blocks")

-- The links in the lines, as { address, first byte, byte after the last }.
local function found(lines)
  local buf = t.open(lines)
  local list = vim.tbl_map(function(link) return { link.address, link.col, link.end_col } end,
    links.list(buf, blocks.scan(buf)))
  table.sort(list, function(a, b) return a[2] < b[2] end)
  return list
end

-- A folder with a note linking to the address, open with the cursor on the
-- link; and what's opened outside nvim, in opened.
local function linking(address, files)
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  for name, text in pairs(files or {}) do vim.fn.writefile(vim.split(text, "\n"), dir .. "/" .. name) end
  vim.fn.writefile({ "# Top", "a [text](" .. address .. ") b", "", "## The end's near!", "" }, dir .. "/from.nd")
  vim.cmd.edit(vim.fn.fnameescape(dir .. "/from.nd"))
  t.cursor(2)
  vim.api.nvim_win_set_cursor(0, { 2, 5 })
  return vim.uv.fs_realpath(dir)
end

local function here() return vim.fs.normalize(vim.uv.fs_realpath(vim.api.nvim_buf_get_name(0)) or vim.api.nvim_buf_get_name(0)) end

local function with_open(fn)
  local open, notify, opened, said = vim.ui.open, vim.notify, {}, {}
  vim.ui.open = function(what) opened[#opened + 1] = what end
  vim.notify = function(text) said[#said + 1] = text end
  local ok, err = pcall(fn, opened, said)
  vim.ui.open, vim.notify = open, notify
  if not ok then error(err, 0) end
end

t.test("links, paths with spaces, and bare web addresses", function()
  t.eq(found({ "[a](b.nd) [c](d e.nd#F g) <https://x.y> https://z.w/q." }),
    { { "b.nd", 0, 9 }, { "d e.nd#F g", 10, 25 }, { "https://x.y", 26, 39 }, { "https://z.w/q", 40, 53 } })
end)

t.test("no links in code, pictures, math or >> code", function()
  t.eq(found({ "`[a](b.nd)` ![c](d e.png) `https://x.y`", "", ">> python", "[a](b.nd) https://x.y", "<<" }), {})
  t.eq(found({ "[G : H] (x y) and f[a](x y)" }), {})
end)

t.test("a path with spaces shows as its text", function()
  t.open({ "see [the ring](Ring Theory.nd) now" })
  t.eq(t.body()[1], "see the ring now")
end)

t.test("Enter opens a note, at a heading if there's one", function()
  local dir = linking("to.nd#second-part", { ["to.nd"] = "# One\nx\n## Second part\ny" })
  t.keys("<CR>")
  t.eq({ here(), vim.fn.line(".") }, { dir .. "/to.nd", 3 })
  t.keys("<C-o>")
  t.eq(here(), dir .. "/from.nd")
end)

t.test("Enter goes to a heading in the note, as written or not", function()
  for _, name in ipairs({ "#The end's near!", "#the-ends-near" }) do
    linking(name)
    t.keys("<CR>")
    t.eq(vim.fn.line("."), 4, name)
  end
end)

t.test("Enter on a note that isn't there: a new one, a file once saved, in a new folder too", function()
  local dir = linking("sub/new note.nd")
  t.keys("<CR>")
  t.eq(vim.api.nvim_buf_get_name(0):sub(-15), "sub/new note.nd")
  t.eq(vim.bo.filetype, "notedown")
  t.eq(vim.uv.fs_stat(dir .. "/sub"), nil)
  vim.cmd("silent write")
  t.ok(vim.uv.fs_stat(dir .. "/sub/new note.nd"))
end)

t.test("Enter opens web pages and files that aren't text outside nvim", function()
  with_open(function(opened)
    linking("https://example.com/a?b=c#d")
    t.keys("<CR>")
    t.eq(opened, { "https://example.com/a?b=c#d" })
    local dir = linking("p.pdf", { ["p.pdf"] = "%PDF-1.7" })
    t.keys("<CR>")
    t.eq({ opened[2]:sub(-6), here() }, { "/p.pdf", dir .. "/from.nd" })
  end)
end)

t.test("Enter says when there's no such file or heading", function()
  with_open(function(_, said)
    linking("rings")
    t.keys("<CR>")
    linking("#Nope")
    t.keys("<CR>")
    t.ok(said[1]:find("no file .*rings$"), said[1])
    t.eq(said[2], "notedown: no heading Nope")
  end)
end)

t.test("Enter off a link goes down a line, or is your own mapping", function()
  linking("to.nd")
  vim.api.nvim_win_set_cursor(0, { 2, 0 })
  t.keys("2<CR>")
  t.eq(vim.fn.line("."), 4)
  vim.keymap.set("n", "<CR>", function() vim.g.entered = 1 end)
  t.keys("<CR>")
  vim.keymap.del("n", "<CR>")
  t.eq(vim.g.entered, 1)
end)

t.test("a link to a missing note is dimmed until it's there", function()
  local dir = linking("to.nd")
  local function dimmed()
    for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(0, -1, 0, -1, { details = true })) do
      if mark[4].hl_group == "NotedownLinkMissing" then return true end
    end
    return false
  end
  t.settle()
  t.eq(dimmed(), true)
  vim.fn.writefile({ "x" }, dir .. "/to.nd")
  vim.api.nvim_exec_autocmds("FocusGained", {})
  t.settle()
  t.eq(dimmed(), false)
end)

t.test("links to web pages and other notes are underlined, not references or headings", function()
  local buf = t.open({ ">> theorem Lagrange", "x", "<<", "", "# Top", "", "@lagrange [web](https://x.org) [note](a b.nd) [other](c.nd#D) [top](#Top) https://y.org" })
  local scan = require("notedown.blocks").scan(buf)
  local found = {}
  require("notedown.links").marks(buf, scan, function(row, col, _, opts)
    if opts.hl_group == "NotedownLinkUnderline" then found[#found + 1] = scan.lines[row + 1]:sub(col + 1, opts.end_col) end
  end)
  table.sort(found)
  t.eq(found, { "https://y.org", "note", "other", "web" })
end)

t.test("a link to a heading in one note, then to one in another", function()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  vim.fn.writefile({ "[b](b.nd#There)", "", "[c](c.nd#There)" }, dir .. "/a.nd")
  vim.fn.writefile({ "1", "2", "3", "4", "5", "# There" }, dir .. "/b.nd")
  vim.fn.writefile({ "1", "# There" }, dir .. "/c.nd")
  for _, step in ipairs({ { 1, "b.nd", 6 }, { 3, "c.nd", 2 } }) do
    vim.cmd.edit(dir .. "/a.nd")
    t.settle()
    vim.api.nvim_win_set_cursor(0, { step[1], 1 })
    t.keys("<CR>")
    t.eq({ vim.fn.expand("%:t"), vim.fn.line(".") }, { step[2], step[3] })
  end
end)

t.test("a web address ends at a bracket that isn't its own", function()
  local function address(line)
    local buf = t.scratch({ line })
    return links.list(buf, require("notedown.blocks").scan(buf))[1].address
  end
  t.eq(address("(see https://x.org/Group_(math))."), "https://x.org/Group_(math)")
  t.eq(address("(https://x.org/a), b"), "https://x.org/a")
end)

t.test("a link's title doesn't show", function()
  t.open({ 'A [link](https://x.org "its title") and more.' })
  t.eq(t.body()[1], "A link and more.")
end)
