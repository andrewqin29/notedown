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

t.test("without numbers in the headings, 1, 2, 3", function()
  t.eq(field("number", with({}, "# Quotients", ">> theorem", "## 2026 in review", ">> lemma", "# More", ">> theorem")),
    { "1", "2", "3" })
  t.eq(field("number", with({}, "# 3. Quotients", "## 2 Cosets", ">> theorem", "## Other", ">> theorem", "## Last",
    ">> theorem")), { "3.2.1", "3.0.1", "3.0.2" })
end)

t.test("what the first line shows, and labels", function()
  local lines = with({}, ">> theorem Lagrange", ">> THEOREM", ">> lemma First isomorphism theorem @iso",
    ">> theorem Orbit–Stabilizer's use", ">> corollary @cor", ">> proof of it", ">> example Named @no")
  t.eq(field("tag", lines), { "Theorem", "Theorem:", "Lemma", "Theorem", "Corollary:", "Proof:", "Example:" })
  t.eq(field("rest", lines), { "Lagrange:", "", "First isomorphism theorem:", "Orbit–Stabilizer’s use:", "", "", "" })
  t.eq(field("label", lines), { "lagrange", "-", "iso", "orbit-stabilizers-use", "cor", "-", "-" })
end)

t.test("joined when the next starts right after the <<", function()
  t.eq(field("joined", { ">> theorem", "x", "<<", ">> proof", "y", "<<", "", ">> proof", "z", "<<", ">> note", "a", "<<",
    ">> lemma", "b", "<<" }), { "-", true, "-", "-" })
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

t.test("references by number", function()
  t.eq(references({ "By @3.1.2, (@3.1.1) and @3.1.2. Not @3.1 or @3.1.20.", "", "# 3. Three", "## 3.1 One",
    ">> theorem", "x", "<<", ">> lemma Second", "x", "<<" }),
    { { "@3.1.2", "Lemma 3.1.2" }, { "@3.1.1", "Theorem 3.1.1" }, { "@3.1.2", "Lemma 3.1.2" } })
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

t.test("how they show without images: title, number, a blank line where joined, and □", function()
  t.open({ ">> theorem Lagrange", "One line.", "<<", ">> proof", "Another.", "<<" })
  local function wide(text, last) return text .. (" "):rep(80 - vim.api.nvim_strwidth(text .. last) - 1) .. last end
  t.eq(vim.list_slice(t.body(), 1, 5),
    { wide("▋  Theorem  Lagrange:", "(1)"), "▋ One line.", "▋", "▋  Proof:", wide("▋ Another.", "□") })
end)

t.test("□ on a line of its own after a formula or a table", function()
  t.open({ ">> proof", "| a |", "|--|", "| b |", "<<", "", "after" })
  local found
  for _, line in ipairs(t.body()) do found = found or line:match("^▋ +□$") end
  t.ok(found, "its own line")
end)

t.test("□ after a line drawn elsewhere: beside it, or below if there's no room", function()
  t.eq(theorems.finish({ { { "abc" } } }, 8), { { { "abc" }, { "   □ " } } })
  t.eq(theorems.finish({ { { "abcdefg" } } }, 8), { { { "abcdefg" } }, { { "      □ " } } })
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
  t.eq(sizes[1], math.ceil(78 * require("notedown.images.terminal").cell().width - 0.001))
end)

t.test("a line with math nearly as wide as the window is drawn whole", function()
  local paragraphs, terminal = require("notedown.paragraphs"), require("notedown.images.terminal")
  local supported = terminal.supported
  terminal.supported = function() return true end
  local function groups(width)
    local buf = t.open({ ">> theorem", "$G$ " .. ("a"):rep(width - 4), "<<" })
    return #paragraphs.find(buf, blocks.scan(buf), 80, function() end)
  end
  local near, far = groups(75), groups(60)
  terminal.supported = supported
  t.eq({ near, far }, { 1, 0 })
end)

t.test("math is black on a light background, and drawn again when that changes", function()
  local pieces = require("notedown.pieces")
  local function color() return vim.api.nvim_get_hl(0, { name = "NotedownMath" }).fg end
  local normal = vim.api.nvim_get_hl(0, { name = "Normal" })
  local buf = t.open({ "text" })
  local function near() return false end
  local out = {}
  for _, bg in ipairs({ 0x101010, 0xe0e0e0 }) do
    vim.api.nvim_set_hl(0, "Normal", { fg = 0x808080, bg = bg })
    require("notedown.highlights").define()
    out[#out + 1] = { color(), pieces.keep(buf, near) }
    pieces.start(buf)
  end
  vim.api.nvim_set_hl(0, "Normal", normal)
  require("notedown.highlights").define()
  t.eq({ out[1][1], out[2][1], out[2][2] }, { 0xffffff, 0, true })
end)
