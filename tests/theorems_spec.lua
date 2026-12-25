-- Theorem blocks (theorems.lua): their numbers, labels and references, and which
-- are joined.
local t = require("tests.t")
local blocks = require("notedown.blocks")
local links = require("notedown.links")
local theorems = require("notedown.theorems")

local function list(lines)
  local buf = t.scratch(lines)
  return theorems.list(buf, blocks.scan(buf))
end

local function field(name, lines)
  return vim.tbl_map(function(block) return block[name] or "-" end, list(lines))
end

-- A block with that first line, after some lines.
local function with(out, ...)
  for _, line in ipairs({ ... }) do
    out[#out + 1] = line
    if line:find("^>>") then vim.list_extend(out, { "x", "<<", "" }) end
  end
  return out
end

t.test("numbered together, within each ## section", function()
  t.eq(field("number", with({}, "# 3. Quotients", ">> definition", "## 3.1 Cosets", ">> theorem", ">> proof", ">> lemma",
    "### Small", ">> corollary", "## 3.2 More", ">> example", ">> proposition", "# 4 Actions", ">> theorem")),
    { "3.0.1", "3.1.1", "-", "3.1.2", "3.1.3", "-", "3.2.1", "4.0.1" })
end)

t.test("what the first line shows, and labels", function()
  local lines = with({}, ">> theorem Lagrange", ">> THEOREM", ">> lemma First isomorphism theorem @iso",
    ">> theorem Orbit–Stabilizer's use", ">> corollary @cor", ">> proof of it", ">> example Named @no")
  t.eq(field("tag", lines), { "Theorem", "Theorem:", "Lemma", "Theorem", "Corollary:", "Proof:", "Example:" })
  t.eq(field("rest", lines), { "Lagrange:", "", "First isomorphism theorem:", "Orbit–Stabilizer’s use:", "", "", "" })
  t.eq(field("label", lines), { "lagrange", "-", "iso", "orbit-stabilizers-use", "cor", "-", "-" })
end)

-- The references in the lines, each { text, what it shows }.
local function references(lines)
  local buf = t.open(lines)
  local out = {}
  for _, link in ipairs(links.list(buf, blocks.scan(buf))) do
    if link.theorem then
      out[#out + 1] = { lines[link.row + 1]:sub(link.col + 1, link.end_col), theorems.reference(link.theorem) }
    end
  end
  return out
end

t.test("references: not in emails, code or math, nor to what isn't there", function()
  local block = { ">> theorem Lagrange", "x", "<<", "" }
  t.eq(references(vim.list_extend({ "By @lagrange, (@Lagrange) and @lagrange--so on.", "" }, block)),
    { { "@lagrange", "Theorem 1" }, { "@Lagrange", "Theorem 1" }, { "@lagrange", "Theorem 1" } })
  t.eq(references(vim.list_extend({ "me@lagrange `@lagrange` $@lagrange$ @lagranges @nobody", "",
    ">> python", "@lagrange", "<<", "" }, block)), {})
end)

t.test("references: a label that starts with _, and 1abc isn't theorem 1", function()
  t.eq(references({ "@_test, @1abc, @1st, @1 and @1.", "", ">> lemma @_test", "x", "<<", ">> lemma @1st", "x", "<<" }),
    { { "@_test", "Lemma 1" }, { "@1st", "Lemma 2" }, { "@1", "Lemma 1" }, { "@1", "Lemma 1" } })
end)

t.test("mistakes are diagnostics, in an indented note too", function()
  local buf = t.open({ "By @x, @nope, `@code` and me@x.org, [a](#Nope), [b](new.nd), [c](nope.txt).", "", ">> lemma A @x", "x", "<<", "",
    ">> note", "  >> lemma B @x", "    y @nope", "  <<", "<<", "", ">> tip" })
  t.wait(400)
  local found = vim.tbl_map(function(d) return { d.lnum + 1, d.col, d.message } end, vim.diagnostic.get(buf))
  table.sort(found, function(a, b) return a[1] < b[1] or a[1] == b[1] and a[2] < b[2] end)
  t.eq({ found[1], found[2], found[4], found[5], found[6], #found }, {
    { 1, 7, "there's no theorem or formula @nope" }, { 1, 36, "there's no heading Nope" },
    { 8, 2, "@x goes to the lemma in line 3, which has the same label" }, { 9, 6, "there's no theorem or formula @nope" },
    { 13, 0, "this block has no <<" }, 6 })
  t.ok(found[3][3]:find("^there's no file .*nope%.txt$"), found[3][3])
  vim.bo.filetype = "text"
  t.eq(vim.diagnostic.get(buf), {})
end)

t.test("a reference shows as its number, and Enter goes there and Ctrl-o back", function()
  t.open({ "By @lagrange here.", "", "# 2. Two", "## 2.1 One", ">> theorem Lagrange", "x", "<<" })
  t.eq(t.body()[1], "By Theorem 2.1.1 here.")
  t.cursor(1)
  vim.api.nvim_win_set_cursor(0, { 1, 5 })
  t.keys("<CR>")
  t.eq(vim.fn.line("."), 5)
  t.keys("<C-o>")
  t.eq(vim.fn.line("."), 1)
end)

t.test("completion after @: the labels", function()
  local complete = require("notedown.complete")
  local buf = t.scratch({ "see @la", "me@la", ">> theorem Lagrange", "x", "<<", ">> proof", "x", "<<" })
  local items = complete.items(buf, 0, 7)
  t.eq(vim.tbl_map(function(item) return { item.textEdit.newText, item.textEdit.range.start.character } end, items),
    { { "@lagrange", 4 } })
  t.eq(complete.items(buf, 1, 5), {})
  vim.api.nvim_buf_set_lines(buf, 0, 1, false, { "see @1" })
  t.eq(complete.items(buf, 0, 6)[1].textEdit.newText, "@1")
end)

t.test("the first line is an image as wide as the text, made with math and without", function()
  local convert = require("notedown.images.convert")
  local cache = require("notedown.images.cache")
  local buf = t.open({ "# 3. Q", ">> theorem On $G$", "x", "<<", ">> proof", "y", "<<" })
  local titles = vim.tbl_filter(function(item) return item.title end, require("notedown.images.find").items(buf))
  t.eq(vim.tbl_map(function(item) return { item.first, item.source.tag, item.source.text, item.source.number } end, titles),
    { { 1, "Theorem", "On $G$:", "(3.0.1)" }, { 4, "Proof:", "", "" } })
  if vim.fn.executable("magick") == 0 then return end
  local dir, sizes = cache.DIR, {}
  cache.DIR = vim.fn.tempname()
  for _, item in ipairs(titles) do
    local path, _, make = convert.png(item.source, 80)
    local done
    make(function(ok) done = ok and "made" or "failed" end)
    for _ = 1, 100 do
      if done then break end
      t.wait(50)
    end
    t.eq(done, "made")
    local file = assert(io.open(path, "rb"))
    local data = file:read(24)
    file:close()
    sizes[#sizes + 1] = data:byte(19) * 256 + data:byte(20)
  end
  cache.DIR = dir
  t.eq(sizes[1], sizes[2])
  t.eq(sizes[1], 78 * require("notedown.images.terminal").cell().width)
end)

t.test("formulas with a label have their own count, and references to them", function()
  local buf = t.scratch({ "## 3.2 Energy", ">> theorem Mass", ">> latex @energy", "E", "<<", "<<", ">> latex", "x", "<<", ">> latex @Mass", "y", "<<",
    ">> latex @two", "z", "<<", "By @energy, @two, @mass and @three." })
  local scan = blocks.scan(buf)
  t.eq(vim.tbl_map(function(block) return { block.number, block.label } end, theorems.equations(buf, scan)),
    { { "3.2.1", "energy" }, { "3.2.2", "mass" }, { "3.2.3", "two" } })
  t.eq(vim.tbl_map(function(link) return theorems.reference(link.theorem) end, links.list(buf, scan)), { "(3.2.1)", "(3.2.3)", "Theorem 3.2.1" })
  t.eq(#links.unknown(buf, scan), 1)
  t.eq(#require("notedown.diagnostics").find(buf), 2)
end)
