-- The help and the example note, which are easily left behind when something changes.
local t = require("tests.t")

t.test(":help notedown has every command, and its tags are right", function()
  local help = table.concat(vim.fn.readfile(t.root .. "/doc/notedown.txt"), "\n")
  for name in pairs(require("notedown.commands").COMMANDS) do
    if name ~= "themes" then t.ok(help:find("\n:" .. name .. "%f[%W]"), "no :" .. name) end
  end
  for tag in help:gmatch("|(notedown%-%w+)|") do t.ok(help:find("*" .. tag .. "*", 1, true), "no tag " .. tag) end
end)

t.test("the example note has no mistakes in it", function()
  local buf = t.scratch(vim.fn.readfile(t.root .. "/doc/example.nd"))
  local scan = require("notedown.blocks").scan(buf)
  t.eq({ #scan.open, #require("notedown.theorems").list(buf, scan) }, { 0, 2 })
  t.eq(#vim.tbl_filter(function(link) return link.theorem end, require("notedown.links").list(buf, scan)), 1)
end)
