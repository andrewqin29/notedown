-- What notedown does before a note is opened, in an nvim of its own.
local t = require("tests.t")

-- What `lua` gives there, after the config, a list of commands.
local function child(config, lua)
  local out = vim.fn.tempname()
  local args = { vim.v.progpath, "--headless", "--clean", "--cmd", "set rtp^=" .. vim.fn.fnameescape(t.root) }
  for _, command in ipairs(config) do vim.list_extend(args, { "-c", command }) end
  vim.list_extend(args, { "-c", ("lua vim.fn.writefile({ vim.json.encode((((function() %s end)()))) }, %q)"):format(lua, out), "-c", "qa!" })
  local done
  vim.system(args, { env = { XDG_CONFIG_HOME = vim.fn.tempname(), XDG_STATE_HOME = vim.fn.tempname() } }, function(result) done = result end)
  for _ = 1, 200 do
    if done then break end
    t.wait(25)
  end
  t.ok(done and vim.fn.filereadable(out) == 1, "nvim's result: " .. vim.inspect(done))
  return vim.json.decode(vim.fn.readfile(out)[1])
end

local MODULES = "local n = 0; for name in pairs(package.loaded) do if name:find('^notedown') then n = n + 1 end end return n"
local NOTE = "edit " .. vim.fn.tempname() .. ".nd"

t.test("nothing is loaded until a note is opened", function()
  t.eq(child({ "edit x.txt" }, MODULES), 0)
  t.eq(child({ NOTE }, "vim.wait(1000, function() return vim.wo.conceallevel == 3 end) return { vim.bo.filetype, vim.wo.conceallevel, vim.treesitter.highlighter.active[vim.api.nvim_get_current_buf()] ~= nil }"),
    { "notedown", 3, true })
end)

t.test("the first note opens in the mode of the settings", function()
  local setup = "lua require('notedown').setup({ mode = 'raw' })"
  t.eq(child({ setup, NOTE }, "return vim.wait(1000, function() return (require('notedown.reading').command()) == 'Raw' end)"), true)
end)

t.test("settings from setup() count, except those in notedown.lua", function()
  local get = "local c = require('notedown.config') return { c.get('theme'), c.get('width'), c.get('justify') }"
  local setup = "lua require('notedown').setup({ theme = 'nord', width = 120, justify = 1 })"
  t.eq(child({ setup, NOTE }, get), { "nord", 120, true })
  local file = "lua vim.fn.mkdir(vim.fn.stdpath('config'), 'p') vim.fn.writefile({ 'return { width = 100 }' }, vim.fn.stdpath('config') .. '/notedown.lua')"
  t.eq(child({ file, setup, NOTE }, get), { "nord", 100, true })
end)
