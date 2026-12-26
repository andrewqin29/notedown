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

t.test("a box fits around its lists, also in a list item", function()
  local function box(lines)
    t.open(lines)
    local out = {}
    for _, line in ipairs(t.body()) do
      if line:find("[┌│└]") then out[#out + 1] = { vim.api.nvim_strwidth(line:match("^ *")), vim.api.nvim_strwidth(line) } end
    end
    return out
  end
  t.eq(box({ ">> boxed", "Rules", "- the longest one", "[x] done", "<<" }), { { 0, 23 }, { 0, 23 }, { 0, 23 }, { 0, 23 }, { 0, 23 } })
  t.eq(box({ "- item", "  >> boxed", "  - the longest one", "  <<" }), { { 4, 27 }, { 4, 27 }, { 4, 27 } })
end)
