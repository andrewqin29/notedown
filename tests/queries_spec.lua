-- Notes' highlight queries, markdown's changed for the format (queries.lua).
local t = require("tests.t")

local function captures(row, col)
  local names = {}
  for _, c in ipairs(vim.treesitter.get_captures_at_pos(0, row, col)) do
    names[#names + 1] = c.capture .. "." .. c.lang
  end
  return names
end

local function has(row, col, name)
  return vim.tbl_contains(captures(row, col), name)
end

t.test("*bold*, _italic_ and __underlined__; **x** is plain", function()
  t.open({ "*b* _i_ **n** __u__" })
  t.ok(has(0, 1, "markup.strong.notedown_inline"), "*b* bold")
  t.ok(not has(0, 1, "markup.italic.notedown_inline"), "*b* not italic")
  t.ok(has(0, 5, "markup.italic.notedown_inline"), "_i_ italic")
  t.ok(not has(0, 10, "markup.strong.notedown_inline"), "**n** plain")
  t.ok(not has(0, 16, "markup.strong.notedown_inline"), "__u__ not bold")
  t.ok(has(0, 16, "markup.underline.notedown_inline"), "__u__ underlined")
  t.ok(not has(0, 10, "markup.underline.notedown_inline"), "**n** not underlined")
end)

t.test("setext headings are paragraphs", function()
  t.open({ "Title", "=====" })
  t.ok(not has(0, 1, "markup.heading.1.notedown"), vim.inspect(captures(0, 1)))
end)

t.test("``` fences show as typed, not as code", function()
  t.open({ "```python", "x = 1", "```" })
  t.eq(vim.tbl_filter(function(c) return c:find("python") or c:find("raw.block") end, captures(1, 0)), {})
  -- the fence lines aren't hidden
  t.eq(vim.list_slice(t.body(), 1, 3), { "```python", "x = 1", "```" })
end)

t.test("markdown files are left as nvim shows them", function()
  local path = vim.fn.tempname() .. ".md"
  vim.fn.writefile({ "**bold** and *italic*", "", "```lua", "local x", "```", ">> note", "x", "<<", "" }, path)
  vim.cmd.edit(path)
  t.settle()
  t.eq(vim.bo.filetype, "markdown")
  t.ok(has(0, 3, "markup.strong.markdown_inline"), "**x** bold")
  t.ok(has(0, 15, "markup.italic.markdown_inline"), "*x* italic")
  t.ok(has(3, 1, "keyword.lua"), "``` code highlighted")
  t.eq(#t.marks(0), 0)
  t.eq(vim.wo.winbar, "")
  t.eq(vim.fn.maparg("<F1>", "n"), "")
end)

t.test("a note is .nd, colored as markdown is", function()
  t.open({ "# A" })
  t.eq(vim.bo.filetype, "notedown")
  t.eq(vim.api.nvim_get_hl(0, { name = "@markup.link.url.notedown_inline" }).link, "@markup.link.url.markdown_inline")
end)
