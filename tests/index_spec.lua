-- Theorems of other notes (index.lua), and the popup about one (preview.lua).
local t = require("tests.t")
local index = require("notedown.index")
local links = require("notedown.links")

local function project(notes)
  local root = vim.uv.fs_realpath(vim.fn.fnamemodify(vim.fn.tempname(), ":h")) .. "/" .. vim.fn.fnamemodify(vim.fn.tempname(), ":t")
  for name, lines in pairs(notes) do
    vim.fn.mkdir(vim.fs.dirname(root .. "/" .. name), "p")
    vim.fn.writefile(lines, root .. "/" .. name)
  end
  vim.fn.mkdir(root .. "/.git", "p")
  return root
end

local function shown()
  local scan = require("notedown.blocks").scan(0)
  return vim.tbl_map(function(link) return link.other and vim.fs.basename(link.other.path) .. " " .. link.other.reference or "own" end,
    links.list(0, scan))
end

local function open(path)
  vim.cmd.edit(path)
  t.settle()
  links.list(0, require("notedown.blocks").scan(0))
  t.ok(vim.wait(3000, function() return index.ready(0) end, 5))
end

local NOTES = {
  ["a.nd"] = { "## 2.1 Sets", ">> theorem Big", "x by @big", "<<", ">> proof", "By @small.", "<<", ">> lemma Small", "y", "<<" },
  ["b/a.nd"] = { ">> lemma Near @small", "z", "<<" },
  ["b/c.nd"] = { "See @big, @small and @mine.", ">> lemma Mine", "`@big`", "<<" },
  [".hidden/d.nd"] = { ">> lemma Hidden", "z", "<<" },
}

t.test("a reference finds another note's theorem, the nearest one, and follows changes", function()
  local root = project(NOTES)
  open(root .. "/b/c.nd")
  t.eq(shown(), { "a.nd Theorem 2.1.1", "a.nd Lemma 1", "own" })
  t.eq(index.find(0, "hidden"), nil)
  vim.fn.writefile({ ">> lemma New", "<<", ">> lemma Small", "<<" }, root .. "/b/a.nd")
  local fresh = index.FRESH
  index.FRESH = -1
  index.check(0)
  index.FRESH = fresh
  t.ok(vim.wait(3000, function() return shown()[2] == "a.nd Lemma 2" end, 5))
end)

t.test("the popup has the theorem, its proof and what refers to it, and Enter goes there", function()
  local root = project(NOTES)
  open(root .. "/b/c.nd")
  vim.api.nvim_win_set_cursor(0, { 1, 5 })
  t.keys("<CR>")
  t.eq(vim.api.nvim_buf_get_lines(0, 0, -1, false), { ">> theorem Big", "x by @big", "<<", ">> proof", "By @small.", "<<", "",
    "### Referred to in", "- a, line 3: x by @big", "- c, line 1: See @big, @small and @mine." })
  vim.api.nvim_win_set_cursor(0, { 9, 0 })
  t.keys("<CR>")
  t.eq({ vim.api.nvim_buf_get_name(0), vim.fn.line(".") }, { root .. "/a.nd", 3 })
end)

t.test("the popup goes by the label, and only lists what refers to that theorem", function()
  local root = project({
    ["a.nd"] = { ">> lemma Other", "<<", ">> lemma X", "first", "<<" },
    ["l.nd"] = { "By @x." },
    ["sub/y.nd"] = { ">> lemma X", "second", "<<" },
    ["sub/l.nd"] = { "Not by the first @x." },
  })
  open(root .. "/l.nd")
  -- Another block is on the row it was on.
  require("notedown.preview").open(0, { path = root .. "/a.nd", label = "x", row = 0, reference = "Lemma 2" })
  t.eq(vim.api.nvim_buf_get_lines(0, 0, -1, false), { ">> lemma X", "first", "<<", "", "### Referred to in", "- l, line 1: By @x." })
  t.keys("q")
end)

t.test("a note that was never saved is found from others", function()
  local root = project({ ["a.nd"] = { "By @fresh." } })
  vim.cmd.edit(root .. "/new.nd")
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "", ">> lemma Fresh", "z", "<<" })
  vim.bo.bufhidden = "hide"
  vim.cmd("hide edit " .. root .. "/a.nd")
  t.settle()
  shown()
  t.ok(vim.wait(3000, function() return index.ready(0) end, 5))
  t.eq(shown(), { "new.nd Lemma 1" })
  links.go(index.find(0, "fresh"))
  t.eq({ vim.api.nvim_buf_get_name(0), vim.fn.line(".") }, { root .. "/new.nd", 2 })
  vim.bo.modified = false
end)
