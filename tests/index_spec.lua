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
