-- Finding >> blocks and ``` fences (blocks.lua, scan).
local t = require("tests.t")
local blocks = require("notedown.blocks")

local function scan(lines) return blocks.scan(t.scratch(lines)) end

local function rows(set)
  local list = vim.tbl_keys(set)
  table.sort(list)
  return list
end

t.test("a callout, with the text after its tag as the title", function()
  local s = scan({ ">> tip Keyboard shortcuts", "Type :toc", "<<" })
  t.eq(#s.blocks, 1)
  t.eq({ s.blocks[1].first, s.blocks[1].last, s.blocks[1].title }, { 0, 2, "Keyboard shortcuts" })
  t.eq(s.blocks[1].kind, blocks.kinds.tip)
end)

t.test("tags in capitals work the same", function()
  t.eq(scan({ ">> NOTE", "x", "<<" }).blocks[1].kind, blocks.kinds.note)
end)

t.test("code tags name the language's parser", function()
  local kind = scan({ ">> py", "x = 1", "<<" }).blocks[1].kind
  t.eq({ kind.code, kind.name }, { "python", "py" })
end)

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

t.test("an unknown tag is not a block", function()
  t.eq(#scan({ ">> nope", "x", "<<" }).blocks, 0)
end)

t.test("a block without its << is not a block", function()
  t.eq(#scan({ ">> note", "never closed" }).blocks, 0)
end)

t.test("no blocks inside a fence", function()
  local s = scan({ "```", ">> note", "x", "<<", "```", "after" })
  t.eq(#s.blocks, 0)
  t.eq(rows(s.fenced), { 0, 1, 2, 3, 4 })
end)

t.test("a fence inside a block is the block's text", function()
  local s = scan({ ">> python", "```", "x", "```", "<<", "```", "fenced" })
  t.eq(#s.blocks, 1)
  t.eq(s.blocks[1].last, 4)
  t.eq(rows(s.fenced), { 5, 6 })
end)

t.test("a fence closes only with a fence as long, of the same character", function()
  local s = scan({ "````", "```", "~~~~", "````", "out" })
  t.eq(rows(s.fenced), { 0, 1, 2, 3 })
end)

t.test("rows: a callout's lines are markdown, its >> and << lines aren't", function()
  local s = scan({ ">> note", "a", "b", "<<" })
  t.eq(rows(s.block), { 0, 1, 2, 3 })
  t.eq(rows(s.verbatim), { 0, 3 })
  t.eq(rows(s.note), { 1, 2 })
  t.eq(s.note[1], blocks.kinds.note)
end)

t.test("rows: code, latex, tikz, mermaid and video blocks aren't markdown", function()
  for _, tag in ipairs({ "python", "latex", "tikz", "mermaid", "video" }) do
    local s = scan({ ">> " .. tag, "a", "<<" })
    t.eq(rows(s.verbatim), { 0, 1, 2 }, tag)
    t.eq(rows(s.note), {}, tag)
  end
end)

t.test("rows: a boxed block's lines are markdown, apart from the box", function()
  local s = scan({ ">> boxed", "a", "<<" })
  t.eq(rows(s.verbatim), { 0, 2 })
  t.eq(rows(s.box), { 1 })
  t.eq(rows(s.note), {})
end)

t.test("the scan is kept until the buffer changes", function()
  local buf = t.scratch({ ">> note", "x", "<<" })
  local first = blocks.scan(buf)
  t.ok(blocks.scan(buf) == first, "same scan")
  vim.api.nvim_buf_set_lines(buf, 1, 2, false, { "y" })
  t.ok(blocks.scan(buf) ~= first, "a new scan")
end)

t.test("blocks in list items: indented as their text is", function()
  local buf = t.scratch({ "- a", "  >> note", "  x", "  - b", "    >> tip", "    y", "    <<", "  <<", "", "text", "  >> note", "  <<" })
  local found = vim.tbl_map(function(b) return { b.first, b.last, b.indent, b.at } end, require("notedown.blocks").scan(buf).blocks)
  t.eq(found, { { 4, 6, 4, 10 }, { 1, 7, 2, 4 } })
end)

t.test("blocks in list items are drawn under the text", function()
  t.open({ "- a", "  >> note", "  x", "  <<", "  b", "- c", "  >> boxed", "  y", "  <<" })
  local body = t.body()
  t.ok(body[2]:find("^    ▋ .*Note$"), body[2])
  t.eq({ body[3], body[4] }, { "    ▋ x", "    b" })
  t.eq(vim.list_slice(body, 6, 8), { "    ┌──────┐", "    │ y    │", "    └──────┘" })
end)

t.test("```code``` at the start of a line isn't a fence", function()
  t.eq(#require("notedown.blocks").scan(t.scratch({ "```a``` b", ">> note", "x", "<<" })).blocks, 1)
  t.eq(#require("notedown.blocks").scan(t.scratch({ "```", "```lua", ">> note", "x", "<<", "```" })).blocks, 0)
end)
