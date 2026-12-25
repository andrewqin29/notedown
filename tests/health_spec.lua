-- :checkhealth notedown, and why images aren't shown.
local t = require("tests.t")

t.test("tmux's setting is only changed if the user says so", function()
  local value, commands = "off", {}
  local env = vim.env.TMUX
  local function system(command)
    commands[#commands + 1] = command[2]
    if command[2] == "display-message" then return "xterm-ghostty\n" end
    if command[2] == "set" then value = command[5] end
    return value .. "\n"
  end
  -- A new copy of the module each time, as it only asks once.
  local function supported(allowed)
    package.loaded["notedown.images.terminal"] = nil
    local terminal = require("notedown.images.terminal")
    local config = require("notedown.config")
    commands = {}
    local result
    t.with({ { vim.fn, "system", system }, { config, "values", { tmux_passthrough = allowed } }, { vim, "notify_once", function() end },
      { vim.api, "nvim_list_uis", function() return { { stdout_tty = true } } end } }, function()
      result = { terminal.supported(), terminal.why() ~= nil, vim.list_contains(commands, "set") }
      t.wait(10)
    end)
    return result
  end
  local before = package.loaded["notedown.images.terminal"]
  vim.env.TMUX = "x"
  local ok, err = pcall(function()
    t.eq(supported(false), { false, true, false }, "off")
    t.eq(supported(true), { true, false, true }, "with the setting")
    t.eq(supported(false), { true, false, false }, "on already")
  end)
  vim.env.TMUX, package.loaded["notedown.images.terminal"] = env, before
  t.ok(ok, err)
end)
