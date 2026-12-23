-- Indenting code in >> blocks as it's typed (indent.lua).
local t = require("tests.t")

-- The code after the keys are typed in an empty block of the language.
local function typed(tag, keys, indent)
  indent = indent or ""
  t.open(indent == "" and { ">> " .. tag, "", "<<" } or { "- item", indent .. ">> " .. tag, indent, indent .. "<<" })
  vim.api.nvim_win_set_cursor(0, { indent == "" and 2 or 3, 0 })
  t.keys("A")
  t.keys(keys)
  t.keys("<Esc>")
  local lines = vim.api.nvim_buf_get_lines(0, indent == "" and 1 or 2, -1, false)
  while lines[#lines]:find("^%s*<*%s*$") do lines[#lines] = nil end
  return lines
end

t.test("python: in after a colon, out after return and for else", function()
  t.eq(typed("python", "def f(x):<CR>if x:<CR>return 1<CR>else:<CR>y = 2<CR>return y"),
    { "def f(x):", "    if x:", "        return 1", "    else:", "        y = 2", "        return y" })
  t.eq(typed("python", "a = {<CR>1: 2,<CR>3: 4"), { "a = {", "    1: 2,", "    3: 4" })
  t.ok(vim.g.python_indent.open_paren ~= "shiftwidth()", "python files' own is as it was")
  t.eq(typed("python", "for a in b:<CR>x<CR><CR>y"), { "for a in b:", "    x", "", "    y" }, "no spaces left")
end)

t.test("as wide as what's there", function()
  t.open({ ">> python", "if a:", "  b", "if c:", "<<" })
  vim.api.nvim_win_set_cursor(0, { 4, 0 })
  t.keys("od<Esc>")
  t.eq(vim.api.nvim_buf_get_lines(0, 3, 5, false), { "if c:", "  d" })
end)

t.test("c, lua, sh, and go with tabs", function()
  t.eq(typed("c", "int main() {<CR>if (x) {<CR>y();<CR>}<CR>return 0;<CR>}"),
    { "int main() {", "    if (x) {", "        y();", "    }", "    return 0;", "}" })
  t.eq(#typed("lua", "if a then<CR>b()<CR>end<CR>c()")[2]:match("^ *") > 0, true)
  t.eq(typed("lua", "if a then<CR>b()<CR>end<CR>c()")[3], "end")
  t.eq(typed("sh", "if a; then<CR>b<CR>fi<CR>c")[3], "fi")
  t.eq(typed("go", "func main() {<CR>x()<CR>}"), { "func main() {", "\tx()", "}" })
end)

t.test("in a list item, and only in code", function()
  t.eq(typed("python", "if a:<CR>b", "  "), { "  if a:", "      b" })
  t.eq(typed("note", "if a:<CR>b"), { "if a:", "b" })
end)

t.test("no filetype is started for it", function()
  local seen = {}
  local id = vim.api.nvim_create_autocmd("FileType", { callback = function(event) seen[#seen + 1] = event.match end })
  typed("rust", "fn main() {<CR>x")
  vim.api.nvim_del_autocmd(id)
  t.ok(not vim.tbl_contains(seen, "rust"), vim.inspect(seen))
end)

t.test("an indentexpr for the note doesn't move code", function()
  t.open({ ">> python", "if a:", "    b", "<<", "text" })
  vim.bo.indentexpr, vim.bo.indentkeys = "0", "0{,0},:,!^F,o,O,e"
  vim.api.nvim_win_set_cursor(0, { 3, 0 })
  t.keys("oelse:<CR>c = {1: 2}<Esc>")
  t.eq(vim.api.nvim_buf_get_lines(0, 1, 6, false), { "if a:", "    b", "else:", "    c = {1: 2}", "<<" })
end)

-- Code in many languages (fixtures/indent/), typed without its indents: a line at a time and a
-- key at a time, it's to come out with them. Where only an indent ends a block, none could tell
-- that one has, so after an empty line it's typed there.
local BY_INDENT = { python = true, nim = true, haskell = true }

for _, file in ipairs(vim.fn.glob(t.root .. "/tests/fixtures/indent/*.txt", false, true)) do
  local language = vim.fn.fnamemodify(file, ":t:r")
  t.test("typing " .. language, function()
    local want, width = vim.fn.readfile(file), 8
    for _, line in ipairs(want) do
      local space = #line:match("^ *")
      if space > 0 then width = math.min(width, space) end
    end
    local keys = {}
    for i, line in ipairs(want) do
      if i > 1 then keys[#keys + 1] = "<CR>" end
      if BY_INDENT[language] and want[i - 1] == "" then
        keys[#keys + 1] = "0<C-d>"
        for _ = 1, #line:match("^ *") do keys[#keys + 1] = "<Space>" end
      end
      for character in vim.trim(line):gmatch(".") do keys[#keys + 1] = character == "<" and "<lt>" or character end
    end
    for _, way in ipairs({ "fast", "slow" }) do
      t.open({ ">> " .. language, "", "<<" })
      vim.bo.shiftwidth = width
      vim.api.nvim_win_set_cursor(0, { 2, 0 })
      vim.keymap.set("i", "<F12>", "<Cmd>lua require('notedown.indent').again()<CR>", { buffer = true })
      t.keys("A")
      -- (nvim only says that the text changed between keys it waits for, so it's said here)
      t.keys(table.concat(keys, way == "slow" and "<F12>" or ""))
      vim.wait(3000, function()
        return vim.trim(vim.api.nvim_buf_get_lines(0, #want, #want + 1, false)[1] or "") == vim.trim(want[#want])
      end, 10)
      t.wait(50)
      t.keys("<Esc>")
      local got = vim.api.nvim_buf_get_lines(0, 1, 1 + #want, false)
      for i, line in ipairs(want) do t.eq(got[i], line, way .. ", line " .. i) end
    end
  end)
end

t.test("a word goes out once it's whole, and a line indented by hand stays", function()
  t.eq(typed("ocaml", "let f =<CR>g<CR>into")[3]:match("^ *") , typed("ocaml", "let f =<CR>g<CR>x")[3]:match("^ *"))
  t.open({ ">> ocaml", "match l with", "| a -> 1", "      | b -> 2", "<<" })
  vim.api.nvim_win_set_cursor(0, { 4, 0 })
  t.keys("A3<CR><Esc>")
  t.eq(vim.api.nvim_buf_get_lines(0, 3, 4, false), { "      | b -> 23" })
  -- fi, on the way to final
  t.open({ ">> sh", "if a; then", "    b", "<<" })
  vim.api.nvim_win_set_cursor(0, { 3, 0 })
  t.keys("A<CR>")
  t.keys("fi")
  t.eq(vim.api.nvim_get_current_line(), "fi")
  t.keys("nal")
  t.eq(vim.api.nvim_get_current_line(), "    final")
  t.keys("<Esc>")
end)
