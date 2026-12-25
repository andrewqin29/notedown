-- What's left of notedown in a buffer whose filetype changes from a note's to another.
local t = require("tests.t")

local function keymaps(buf)
  local out = {}
  for _, mode in ipairs({ "n", "x", "i" }) do
    for _, map in ipairs(vim.api.nvim_buf_get_keymap(buf, mode)) do out[#out + 1] = mode .. " " .. map.lhs end
  end
  return out
end

local NAMES = { "conceallevel", "linebreak", "breakindent", "winbar", "foldmethod", "foldexpr", "foldtext", "fillchars", "winhighlight" }
local function options()
  local out = {}
  for _, name in ipairs(NAMES) do out[name] = vim.wo[name] end
  for _, name in ipairs({ "formatexpr", "formatlistpat", "indentexpr" }) do out[name] = vim.bo[name] end
  return out
end

local LINES = { "# Title", "", ">> note", "Some *bold* text.", "<<", "", ">> python", "print(1)", "<<", ">> output", "1", "<<" }

t.test("a note that becomes another file is left alone", function()
  vim.cmd("enew")
  vim.bo.filetype = "text"
  local before, maps = options(), keymaps(0)
  local buf = t.open(LINES)
  t.ok(#t.marks(buf) > 0, "marks")
  vim.bo.filetype = "text"
  t.settle()
  t.eq(t.marks(buf), {}, "marks")
  t.eq(options(), before, "options")
  t.eq(keymaps(buf), maps, "mappings")
  -- Neither a new footnote's text is added, nor an edit to an output undone.
  t.keys("ggOabc[^x]<Esc>")
  vim.api.nvim_buf_set_lines(buf, -3, -2, false, { "2" })
  vim.cmd("write")
  t.settle()
  local lines = vim.fn.readfile(vim.api.nvim_buf_get_name(buf))
  t.eq({ lines[1], lines[#lines - 1], #lines }, { "abc[^x]", "2", #LINES + 2 })
end)

t.test("and a note again if it's changed back, also from reading mode", function()
  local buf = t.open(LINES)
  vim.cmd("Read")
  t.settle()
  vim.bo.filetype = "text"
  t.settle()
  t.ok(not require("notedown.reading").active(), "left reading mode")
  t.ok(vim.bo.modifiable, "modifiable")
  vim.bo.filetype = "notedown"
  t.settle()
  t.ok(#t.marks(buf) > 0, "marks")
  t.ok(vim.fn.maparg("<S-CR>", "n") ~= "" or vim.fn.maparg("<S-CR>", "n", false, true).buffer == 1, "mappings")
end)

t.test("without the short commands", function()
  t.open(LINES)
  t.ok(vim.api.nvim_buf_get_commands(0, {}).Read, "in the note")
  vim.bo.filetype = "text"
  t.eq(vim.tbl_keys(vim.api.nvim_buf_get_commands(0, {})), {})
  t.eq(vim.fn.maparg("<CR>", "c"), "")
end)
