-- Finding >> blocks and ``` fences (blocks.lua, scan).
local t = require("tests.t")
local blocks = require("notedown.blocks")

local function scan(lines) return blocks.scan(t.scratch(lines)) end

local function rows(set)
  local list = vim.tbl_keys(set)
  table.sort(list)
  return list
end

t.test("any language nvim knows is code, by name, file ending or another name", function()
  local function code(tag)
    local block = scan({ ">> " .. tag, "x", "<<" }).blocks[1]
    return block and block.kind.code
  end
  t.eq({ code("haskell"), code("js"), code("C#"), code("objective-c"), code("lean"), code("text") },
    { "haskell", "javascript", "cs", "objc", "lean", "text" })
  t.eq(code("lua"), "lua")
  t.eq({ code("theorem"), code("proof"), code("example") }, {})
end)

t.test("a fence inside a block is the block's text", function()
  local s = scan({ ">> python", "```", "x", "```", "<<", "```", "fenced" })
  t.eq(#s.blocks, 1)
  t.eq(s.blocks[1].last, 4)
  t.eq(rows(s.fenced), { 5, 6 })
end)

t.test("blocks in list items: indented as their text is", function()
  local buf = t.scratch({ "- a", "  >> note", "  x", "  - b", "    >> tip", "    y", "    <<", "  <<", "", "text", "  >> note", "  <<" })
  local found = vim.tbl_map(function(b) return { b.first, b.last, b.indent, b.at } end, require("notedown.blocks").scan(buf).blocks)
  t.eq(found, { { 4, 6, 4, 10 }, { 1, 7, 2, 4 } })
end)
