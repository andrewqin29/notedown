-- Settings for editing a note: the same as Neovim's for markdown, plus ]] and [[ to
-- jump between headings.

if vim.b.did_ftplugin then return end
vim.b.did_ftplugin = 1

-- The language that notes are parsed as has to be there by now.
require("notedown").load()

vim.bo.comments = "fb:*,fb:-,fb:+,n:>"
vim.bo.commentstring = "<!-- %s -->"
vim.opt_local.formatoptions:append("tcqln")
vim.opt_local.formatoptions:remove({ "r", "o" })
vim.bo.formatexpr = "v:lua.require'notedown.format'.expr()"
vim.bo.omnifunc = "v:lua.require'notedown.complete'.omni"
vim.bo.expandtab = true
-- Tab moves by two, as :autoindent does. Code is indented by 'tabstop' (indent.lua).
vim.bo.tabstop, vim.bo.softtabstop, vim.bo.shiftwidth = 4, 2, 2
vim.b.undo_ftplugin = "setl com< cms< fo< fex< ofu< et< ts< sts< sw<"

pcall(vim.treesitter.start, 0, "notedown")

-- Jump to the next heading (step 1) or the previous one (step -1). Takes a count.
local function jump(step)
  local row = vim.api.nvim_win_get_cursor(0)[1] - 1
  local rows = {}
  for _, heading in ipairs(require("notedown.headings").list(0)) do
    if (heading.row - row) * step > 0 then table.insert(rows, step > 0 and #rows + 1 or 1, heading.row) end
  end
  local to = rows[math.min(vim.v.count1, #rows)]
  if not to then return end
  vim.cmd("normal! m'")
  vim.api.nvim_win_set_cursor(0, { to + 1, 0 })
end
vim.keymap.set({ "n", "x" }, "]]", function() jump(1) end, { buffer = true, desc = "Next heading" })
vim.keymap.set({ "n", "x" }, "[[", function() jump(-1) end, { buffer = true, desc = "Previous heading" })
