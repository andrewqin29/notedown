-- notedown's tests:
--
--   nvim --headless --clean -u tests/run.lua                 all of them
--   nvim --headless --clean -u tests/run.lua -- toc          those whose name has "toc"
--   nvim --headless --clean -u tests/run.lua -- --update     rewrite the snapshots
--   nvim --headless --clean -u tests/run.lua -- --jobs 1     all, in this nvim alone
--
-- All of them are run by several nvims at once (tests/parallel.lua).
-- They need only Neovim, which comes with the markdown parsers and queries.

local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
vim.opt.rtp:prepend(root)
package.path = root .. "/?.lua;" .. package.path

-- (the settings are kept there, and were in the other before)
vim.env.XDG_CONFIG_HOME, vim.env.XDG_STATE_HOME = vim.fn.tempname(), vim.fn.tempname()
-- (a link, as many have to their dotfiles)
local dotfiles = vim.fn.tempname()
vim.fn.mkdir(dotfiles, "p")
assert(vim.uv.fs_symlink(dotfiles, vim.env.XDG_CONFIG_HOME))
vim.o.columns, vim.o.lines = 80, 40
vim.o.laststatus = 0
vim.o.ruler = false
vim.o.showmode = false
vim.o.swapfile = false
vim.cmd("filetype plugin indent on")
vim.cmd.runtime("plugin/notedown.lua")
-- (tests use its modules without opening a note first)
require("notedown").load()

local t = require("tests.t")
local filter, jobs, worker, only
local args = vim.v.argv
local dashes = vim.fn.index(args, "--")
if dashes >= 0 then
  local i = dashes + 2
  while i <= #args do
    if args[i] == "--update" then
      t.update = true
    elseif args[i] == "--jobs" then
      jobs = tonumber(args[i + 1])
      i = i + 1
    elseif args[i] == "--worker" then -- one spec file, or one test of it
      worker, only = args[i + 1], tonumber(args[i + 2])
      break
    else
      filter = args[i]
    end
    i = i + 1
  end
end

-- Scheduled rather than in VimEnter itself, where the files tests open
-- wouldn't get their autocommands (FileType...).
vim.schedule(function()
  local ok, err = xpcall(function()
    local tests = t.load(vim.fn.glob(root .. "/tests/" .. (worker or "*_spec") .. ".lua", false, true))
    if worker or filter or t.update or jobs == 1 then
      t.run(filter, only)
    else
      require("tests.parallel").run(tests, jobs)
    end
  end, debug.traceback)
  if not ok then
    io.stdout:write("\nFAIL to start: " .. err .. "\n")
    vim.cmd("cquit 1")
  end
end)
