-- Completion of >> tags (complete.lua).
local t = require("tests.t")
local complete = require("notedown.complete")

-- The items with the cursor at the | in the lines.
local function items(lines)
  for row, line in ipairs(lines) do
    local col = line:find("|", 1, true)
    if col then
      lines[row] = line:sub(1, col - 1) .. line:sub(col + 1)
      return complete.items(t.scratch(lines), row - 1, col - 1)
    end
  end
end

local function first(lines)
  local item = items(lines)[1]
  return item and { item.textEdit.newText, item.textEdit.range.start.character }
end

t.test("after >> come the tags, with the << a block needs", function()
  t.eq(first({ ">>|" }), { " note\n$0\n<<", 2 })
  t.eq(first({ ">> |" }), { "note\n$0\n<<", 3 })
  t.eq(first({ ">> no|" }), { "note\n$0\n<<", 3 })
  t.eq(first({ ">> no|", "", ">> tip", "x", "<<" }), { "note\n$0\n<<", 3 }, "a block below has its own")
end)

t.test("no second << for a block that has one", function()
  t.eq(first({ ">> no|", "x", "<<" }), { "note", 3 })
  t.eq(first({ ">> note", ">> lat|", "x", "<<", "<<" }), { "note", 3 })
  t.eq(first({ ">> note", ">> lat|", "<<" }), { "note\n$0\n<<", 3 }, "the << is the callout's")
end)

t.test("nothing elsewhere: in text, quotes, code and fences", function()
  t.eq(items({ "a >> no|" }), {})
  t.eq(items({ "> no|" }), {})
  t.eq(items({ ">> note my title|" }), {})
  t.eq(items({ ">> python", ">> no|", "<<" }), {})
  t.eq(items({ "```", ">> no|", "```" }), {})
end)

t.test("after >> video come its words, once each", function()
  local function labels(line)
    return vim.tbl_map(function(item) return item.label end, items({ line, "a.mp4", "<<" }))
  end
  t.eq(labels(">> video |"), { "auto", "loop", "mute" })
  t.eq(labels(">> video auto l|"), { "loop", "mute" })
  t.eq(labels(">> title |"), { "boxed" })
  t.eq(labels(">> boxed t|"), { "title", "subtitle" })
  t.eq(labels(">> boxed title |"), {})
  t.eq(labels(">> subtitle |"), { "boxed" })
  t.eq(labels(">> title boxed |"), {})
end)

t.test("every tag offered is a block", function()
  for _, item in ipairs(items({ ">>|" })) do
    t.eq(#require("notedown.blocks").scan(t.scratch({ ">> " .. item.label, "x", "<<" })).blocks, 1, item.label)
  end
end)
