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

t.test("nothing elsewhere: in text, quotes, code and fences", function()
  t.eq(items({ "a >> no|" }), {})
  t.eq(items({ "> no|" }), {})
  t.eq(items({ ">> note my title|" }), {})
  t.eq(items({ ">> python", ">> no|", "<<" }), {})
  t.eq(items({ "```", ">> no|", "```" }), {})
end)

t.test("Ctrl-x Ctrl-o completes tags and labels, and Enter then adds the <<", function()
  t.open({ ">> theorem Lagrange", "x", "<<", "" })
  t.keys("Go>> theo<C-x><C-o>")
  t.eq(vim.api.nvim_get_current_line(), ">> theorem")
  t.keys("<C-y><CR><Esc>")
  t.eq(vim.api.nvim_buf_get_lines(0, -4, -1, false), { ">> theorem", "", "<<" })
  t.keys("ggOBy @la<C-x><C-o><C-y><Esc>")
  t.eq(vim.api.nvim_get_current_line(), "By @lagrange")
  t.keys("ggOBy >> th<C-x><C-o><Esc>")
  t.eq(vim.api.nvim_get_current_line(), "By >> th")
end)
