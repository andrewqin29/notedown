-- :autoindent indents what's in >> blocks by two spaces, and blocks in blocks by two more:
--
--   >> note
--     Some text.
--     >> latex
--       x^2
--     <<
--   <<
--
-- This is only to make the text easier to read. blocks.lua takes the spaces off again, so
-- the note is drawn, run and exported the same way with and without them.
--
-- :autoindent on does it each time a note is saved, until :autoindent off. This is remembered.

local M = {}

local function file() return vim.fn.stdpath("state") .. "/notedown/autoindent" end

local on -- nil until it's read from the file

function M.on()
  if on == nil then
    local ok, lines = pcall(vim.fn.readfile, file())
    on = ok and lines[1] == "on"
  end
  return on
end

function M.set(value)
  on = value
  vim.fn.mkdir(vim.fs.dirname(file()), "p")
  if not pcall(vim.fn.writefile, { value and "on" or "off" }, file()) then
    vim.notify("notedown: can't write " .. file(), vim.log.levels.WARN)
  end
end

-- The spaces to add in a block that's being typed.
function M.step() return M.on() and (" "):rep(require("notedown.blocks").STEP) or "" end

-- The note's lines, indented.
function M.lines(scan)
  local blocks = require("notedown.blocks")
  local pad, tags = {}, {}
  for _, block in ipairs(scan.blocks) do
    -- One that's indented already, but is missing a << in it, stays as it is.
    local step = scan.flat[block.first] and 0 or blocks.STEP
    if not (block.kind.bg or block.kind.banner) then
      -- A tag in code probably means that its << is missing, and that it ends at another's. Then
      -- what's between them isn't code.
      for row = block.first + 1, block.last - 1 do
        if blocks.starts(scan.lines[row + 1]) then step = block.pad end
      end
    end
    for row = block.first + 1, block.last - 1 do pad[row] = (pad[row] or 0) + step end
    tags[block.last] = block
  end
  local out = {}
  for i, line in ipairs(scan.lines) do
    if tags[i - 1] then line = (" "):rep(tags[i - 1].indent) .. "<<" end
    out[i] = line == "" and "" or (" "):rep(pad[i - 1] or 0) .. line
  end
  return out
end

-- Indents the note. Only changes the spaces at the start of lines, so that the cursor and
-- marks stay in the text.
function M.format(buf)
  local scan = require("notedown.blocks").scan(buf)
  local changed = false
  local win = vim.api.nvim_get_current_win()
  local cursor = vim.api.nvim_win_get_buf(win) == buf and vim.api.nvim_win_get_cursor(win) or nil
  for i, line in ipairs(M.lines(scan)) do
    local old = scan.raw[i]
    if line ~= old then
      local before, after = #old:match("^ *"), #line:match("^ *")
      vim.api.nvim_buf_set_text(buf, i - 1, 0, i - 1, before, { (" "):rep(after) })
      if cursor and cursor[1] == i then cursor[2] = math.max(cursor[2] + after - before, 0) end
      changed = true
    end
  end
  if not changed then return end
  if cursor then vim.api.nvim_win_set_cursor(win, cursor) end
  -- Outputs are read-only, but they're indented too.
  require("notedown.locked").accept(buf)
end

-- Adds it to saving. After an undo it's left out, since a change would delete what can be
-- redone.
function M.attach(buf)
  vim.api.nvim_create_autocmd("BufWritePre", {
    group = vim.api.nvim_create_augroup("notedown.autoindent." .. buf, { clear = true }),
    buffer = buf,
    callback = function()
      if not M.on() or not vim.bo[buf].modifiable then return end
      local undo = vim.fn.undotree(buf)
      if undo.seq_cur < undo.seq_last then return end
      pcall(vim.cmd.undojoin)
      M.format(buf)
    end,
  })
end

function M.setup()
  vim.api.nvim_create_user_command("Autoindent", function(args)
    if args.args == "on" or args.args == "off" then
      M.set(args.args == "on")
      return vim.notify(M.on() and "Notes are indented when they're saved" or "Notes aren't indented when they're saved")
    elseif args.args ~= "" then
      return vim.notify("It's :autoindent, :autoindent on or :autoindent off", vim.log.levels.WARN)
    end
    require("notedown.live").to_editor()
    local buf = vim.api.nvim_get_current_buf()
    if vim.bo[buf].filetype ~= "notedown" then return vim.notify("notedown: :autoindent works in notes", vim.log.levels.WARN) end
    if not vim.bo[buf].modifiable then
      return vim.notify("notedown: the note can't be edited in reading mode", vim.log.levels.WARN)
    end
    M.format(buf)
  end, {
    nargs = "?",
    complete = function() return { "on", "off" } end,
    desc = "Indent what's in >> blocks, or do it on each save",
  })
end

return M
