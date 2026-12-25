-- notedown's commands. Outside notes there's only :Notedown, which has them all:
-- `:Notedown read`, `:Notedown theme winter` and so on. On its own it turns rendering on or off.
--
-- In notes there are short ones too, :Read, :Theme and so on, unless there's a command with that
-- name already. They can be typed in lowercase: Neovim only allows commands that start with a
-- capital letter, but in notes, Enter after :read runs `:Notedown read` instead. Neovim's own
-- commands still work, because they take an argument: ":read file" inserts a file, and
-- ":help topic" opens Neovim's help.

local M = {}

local function warn(text) vim.notify("notedown: " .. text, vim.log.levels.WARN) end

local function starting(names, start)
  return vim.tbl_filter(function(name) return vim.startswith(name, start:lower()) end, names)
end

local function theme(args)
  local themes = require("notedown.themes")
  if args == "" then themes.open() else themes.set(args) end
end

local function theme_names()
  return vim.tbl_map(function(entry) return entry.id end, require("notedown.themes").list())
end

-- By name: `run`, called with what's typed after it; `args`, a pattern for what can be after it
-- when it's typed in lowercase, by default nothing; `complete`, the words to offer there.
M.COMMANDS = {
  read = { desc = "Toggle reading mode", run = function() require("notedown.reading").toggle(false) end },
  raw = { desc = "Toggle raw mode: nothing rendered", run = function() require("notedown.reading").toggle(true) end },
  live = {
    desc = "Toggle a live preview beside the note, or flip the two",
    args = "%S*",
    complete = function() return { "flip" } end,
    run = function(args)
      local live = require("notedown.live")
      if args == "" then return live.toggle() end
      if args == "flip" then return live.flip() end
      warn("it's :live or :live flip")
    end,
  },
  toc = { desc = "Table of contents of the note", run = function() require("notedown.toc").open() end },
  setwidth = {
    desc = "Fix the width of notes' text, 0 to fill the window",
    args = "%d*",
    run = function(args) require("notedown.width").command(args) end,
  },
  theme = { desc = "Pick a theme for notes", args = "%S*", complete = theme_names, run = theme },
  themes = { desc = "Pick a theme for notes", args = "%S*", complete = theme_names, run = theme },
  paste = {
    desc = "Add the clipboard's picture to the note",
    args = ".*",
    run = function(args)
      require("notedown.live").to_editor()
      require("notedown.paste").paste(args)
    end,
  },
  autoindent = {
    desc = "Indent what's in >> blocks, or do it on each save",
    args = "%S*",
    complete = function() return { "on", "off" } end,
    run = function(args) require("notedown.autoindent").command(args) end,
  },
  config = { desc = "notedown's settings", run = function() require("notedown.config").open() end },
  export = {
    desc = "Save the note as a PDF",
    run = function()
      require("notedown.live").to_editor()
      require("notedown.export_box").open()
    end,
  },
  help = { desc = "notedown's help", run = function() require("notedown.help").open() end },
}

function M.run(name, args)
  local command = M.COMMANDS[name]
  if not command then return warn(("there's no :Notedown %s"):format(name)) end
  command.run(vim.trim(args or ""))
end

-- What to run for a typed command line, or nil if it isn't one of ours.
function M.typed(line)
  local name, args = line:match("^(%l+)%s*(.-)%s*$")
  if name == "h" then name = "help" end
  local command = M.COMMANDS[name]
  if not command or not args:find("^" .. (command.args or "") .. "$") then return nil end
  return vim.trim(("Notedown %s %s"):format(name, args))
end

local CR = vim.keycode("<CR>")

-- The mapping of Enter that ours takes the place of in notes, if there is one.
local function their_map()
  for _, map in ipairs(vim.api.nvim_get_keymap("c")) do
    if vim.keycode(map.lhs) == CR then return map end
  end
end

-- Runs a mapping that calls a function, which can't be done while ours is worked out.
function M.theirs()
  local map = their_map()
  if map then map.callback() end
end

local function enter()
  local command = vim.fn.getcmdtype() == ":" and M.typed(vim.fn.getcmdline())
  if command then return vim.keycode("<C-u>") .. command .. CR end
  local map = their_map()
  if not map then
    -- Ctrl-] first expands any abbreviation, which a mapping would skip.
    return vim.fn.wildmenumode() == 1 and CR or vim.keycode("<C-]>") .. CR
  end
  if map.expr == 1 then
    local keys = map.callback and map.callback() or map.rhs and vim.api.nvim_eval(map.rhs) or ""
    return map.replace_keycodes == 1 and vim.keycode(keys) or keys
  elseif map.callback then
    return vim.keycode("<Cmd>lua require('notedown.commands').theirs()<CR>")
  end
  local keys = vim.keycode(map.rhs or "")
  if map.noremap == 1 or keys:find(CR, 1, true) then return keys end
  vim.api.nvim_feedkeys(keys, "im", false)
  return ""
end

local function capital(name) return name:sub(1, 1):upper() .. name:sub(2) end

local added = {} -- the names of the short commands, by buffer

-- Adds the short commands to a buffer.
function M.attach(buf)
  M.detach(buf)
  added[buf] = {}
  local taken = vim.tbl_extend("force", vim.api.nvim_get_commands({}), vim.api.nvim_buf_get_commands(buf, {}))
  for name, command in pairs(M.COMMANDS) do
    if not taken[capital(name)] then
      vim.api.nvim_buf_create_user_command(buf, capital(name), function(opts) M.run(name, opts.args) end, {
        nargs = command.args and "?" or 0,
        complete = command.complete and function(start) return starting(command.complete(), start) end or nil,
        desc = "notedown: " .. command.desc,
      })
      table.insert(added[buf], capital(name))
    end
  end
  vim.keymap.set("c", "<CR>", enter, { buffer = buf, expr = true, replace_keycodes = false, desc = "notedown's commands in lowercase" })
end

function M.detach(buf)
  for _, name in ipairs(added[buf] or {}) do pcall(vim.api.nvim_buf_del_user_command, buf, name) end
  added[buf] = nil
  pcall(vim.keymap.del, "c", "<CR>", { buffer = buf })
end

local function complete(start, line)
  local name, args = line:match("Notedown!?%s+(%S+)(%s+)")
  if not name then return starting(vim.tbl_filter(function(n) return n ~= "themes" end, vim.fn.sort(vim.tbl_keys(M.COMMANDS))), start) end
  local command = args and M.COMMANDS[name]
  return command and command.complete and starting(command.complete(), start) or {}
end

function M.setup()
  vim.api.nvim_create_user_command("Notedown", function(opts)
    local name, args = opts.args:match("^(%S*)%s*(.*)$")
    if name == "" then return require("notedown.render").toggle() end
    M.run(name, args)
  end, { nargs = "*", complete = complete, desc = "notedown's commands. On its own, toggles rendering notes" })
end

return M
