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

t.test("links, paths with spaces, and bare web addresses", function()
  t.eq(found({ "[a](b.nd) [c](d e.nd#F g) <https://x.y> https://z.w/q." }),
    { { "b.nd", 0, 9 }, { "d e.nd#F g", 10, 25 }, { "https://x.y", 26, 39 }, { "https://z.w/q", 40, 53 } })
end)

t.test("no links in code, pictures, math or >> code", function()
  t.eq(found({ "`[a](b.nd)` ![c](d e.png) `https://x.y`", "", ">> python", "[a](b.nd) https://x.y", "<<" }), {})
  t.eq(found({ "[G : H] (x y) and f[a](x y)" }), {})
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
  local opened = {}
  t.with({ { vim.ui, "open", function(what) opened[#opened + 1] = what end } }, function()
    linking("https://example.com/a?b=c#d")
    t.keys("<CR>")
    t.eq(opened, { "https://example.com/a?b=c#d" })
    local dir = linking("p.pdf", { ["p.pdf"] = "%PDF-1.7" })
    t.keys("<CR>")
    t.eq({ opened[2]:sub(-6), here() }, { "/p.pdf", dir .. "/from.nd" })
  end)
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
