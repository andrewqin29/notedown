-- Citations and the .bib file (citations.lua).
local t = require("tests.t")
local citations = require("notedown.citations")

local BIB = [[
@string{ams = "American Mathematical Society"}
@comment{x}
@article{erdos,
  author = "Erd{\H{o}}s, Paul and P{\'a}l Tur{\'a}n and van der Waerden, B. L.",
  title = {On {S}ome $\mathbb{F}_p$ Sequences}, journal = {J. London}, volume = 11, number = {4},
  pages = {261--264}, year = 1936, doi = {10.1112/x},
}
@book{Lang:2002, title = "The ``best'' \TeX{} {\"o} \& {\ss}" # { book}, publisher = ams, year = {2002} }
@book{broken, title = {never closed
@misc{last, author = {Gowers, W. Timothy and others}, title = {Last}, year = 2010}
]]

t.test("reads a .bib file, past a mistake in it", function()
  local list = citations.parse(BIB)
  t.eq(vim.tbl_map(function(source) return { source.key, source.row } end, list), { { "erdos", 2 }, { "Lang:2002", 7 }, { "broken", 8 }, { "last", 9 } })
  t.eq(citations.describe(list[1]), {
    text = "P. Erdős, P. Turán, and B. L. van der Waerden, *On Some $\\mathbb{F}_p$ Sequences*, J. London 11(4), 1936, pp. 261–264.",
    url = "https://doi.org/10.1112/x",
  })
  t.eq(citations.describe(list[2]).text, "*The “best” TeX ö & ß book*, American Mathematical Society, 2002.")
  t.eq(citations.describe(list[4]).text, "W. T. Gowers et al., *Last*, 2010.")
end)

t.test("addresses stay as they are, a comment has no sources, and a group is one name", function()
  local list = citations.parse([[
@comment{old: @book{gone, title = {Gone}}}
@book(key, year=2024)
@misc{who, author = {{World Health Organization} and {Barnes and Noble, Inc.} and Erd{\H o}s, Paul}, title = {T},
  url = {https://a.org/~x/b--c\_d}, year = 2020}
@misc{pre, title = {P}, eprint = {math/0601--1}}
]])
  t.eq(vim.tbl_map(function(source) return { source.key, source.row } end, list), { { "key", 1 }, { "who", 2 }, { "pre", 4 } })
  t.eq(list[1].fields.year, "2024")
  t.eq(citations.describe(list[2]), { text = "World Health Organization, Barnes and Noble, Inc., and P. Erdős, *T*, 2020.",
    url = "https://a.org/~x/b--c_d" })
  t.eq(citations.describe(list[3]).url, "https://arxiv.org/abs/math/0601--1")
end)

t.test("citations are numbered in order, listed at the end, and follow the file", function()
  local folder = vim.fn.tempname()
  vim.fn.mkdir(folder .. "/sub", "p")
  vim.fn.writefile(vim.split(BIB, "\n"), folder .. "/references.bib")
  vim.fn.writefile({ "By @last, @Lang:2002. And @last's @lagrange, `@erdos`, @nope", "", ">> theorem Lagrange", "x", "<<" }, folder .. "/sub/a.nd")
  vim.cmd.edit(folder .. "/sub/a.nd")
  t.settle()
  local scan = require("notedown.blocks").scan(0)
  local links = require("notedown.links")
  t.eq(vim.tbl_map(function(link) return link.number or link.theorem.label end, links.list(0, scan)), { 1, 2, 1, "lagrange" })
  t.eq(vim.tbl_map(function(source) return source.key end, links.cited(0, scan)), { "last", "Lang:2002" })
  t.eq(links.unknown(0, scan)[1].label, "nope")
  t.eq(links.outdated(0), false)
  vim.fn.writefile({ "@misc{nope, title={Now}}" }, folder .. "/references.bib")
  t.eq(links.outdated(0), true)
  t.eq(vim.tbl_map(function(source) return source.key end, links.cited(0, scan)), { "nope" })
end)
