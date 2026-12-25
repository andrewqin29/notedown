-- :Notedown, and the short commands in notes (commands.lua).
local t = require("tests.t")
local commands = require("notedown.commands")

t.test("outside notes there's only :Notedown, and Enter is as it was", function()
  local names = vim.tbl_keys(vim.api.nvim_get_commands({}))
  t.ok(vim.list_contains(names, "Notedown"))
  for name in pairs(commands.COMMANDS) do
    t.ok(not vim.list_contains(names, name:sub(1, 1):upper() .. name:sub(2)), name)
  end
  vim.cmd("enew")
  t.eq(vim.fn.maparg("<CR>", "c"), "")
end)

t.test("which typed lines are ours, and which are Neovim's", function()
  local typed = {}
  for _, line in ipairs({ "read", "read file", "h", "help x", "theme", "theme  nord ", "setwidth 100", "setwidth x", "live flip",
    "paste my rings", "Read", "w", "1,2read" }) do
    typed[#typed + 1] = commands.typed(line) or false
  end
  t.eq(typed, { "Notedown read", false, "Notedown help", false, "Notedown theme", "Notedown theme nord", "Notedown setwidth 100", false,
    "Notedown live flip", "Notedown paste my rings", false, false, false })
end)

t.test("a user's own command and mappings of Enter still work in notes", function()
  local ran = {}
  vim.g.ran = 0
  vim.api.nvim_create_user_command("Export", function() ran[#ran + 1] = "export" end, {})
  t.open({ "text" })
  vim.cmd("Export")
  t.eq(ran, { "export" })
  local function check(what, rhs, opts)
    vim.g.ran = 0
    vim.keymap.set("c", "<CR>", rhs, opts)
    t.keys(":let g:ran += 1<CR>")
    t.eq({ vim.g.ran, vim.fn.mode() }, { 1, "n" }, what)
    t.keys(":raw<CR>")
    t.ok(require("notedown.reading").active(), what .. ", :raw")
    vim.cmd("Raw")
    vim.keymap.del("c", "<CR>")
  end
  check("keys", "<C-]><CR>")
  check("an expression", function() return "<CR>" end, { expr = true })
  check("a function", function() vim.api.nvim_feedkeys(vim.keycode("<CR>"), "n", false) end)
  vim.keymap.set("c", "<Plug>(enter)", "<CR>")
  check("a remapped one", "<Plug>(enter)", { remap = true })
  vim.api.nvim_del_user_command("Export")
end)
