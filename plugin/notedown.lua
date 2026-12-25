-- Runs each time Neovim starts, so it only has what's needed to open a note. The rest is loaded by
-- the first one (lua/notedown/init.lua).

if vim.g.loaded_notedown then return end
vim.g.loaded_notedown = true

vim.filetype.add({ extension = { nd = "notedown" } })

vim.api.nvim_create_autocmd("FileType", {
  group = vim.api.nvim_create_augroup("notedown.load", { clear = true }),
  pattern = "notedown",
  once = true,
  callback = function() require("notedown").load() end,
})

vim.api.nvim_create_user_command("Notedown", function(opts)
  require("notedown").load()
  require("notedown.commands").main(opts.args)
end, {
  nargs = "*",
  complete = function(...)
    require("notedown").load()
    return require("notedown.commands").complete(...)
  end,
  desc = "notedown's commands. On its own, toggles rendering notes",
})

-- Notes that are open already, if the plugin was loaded late.
for _, buf in ipairs(vim.api.nvim_list_bufs()) do
  if vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].filetype == "notedown" then
    require("notedown").load()
    break
  end
end
