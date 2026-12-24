-- :paste (paste.lua), with a pretend clipboard.
local t = require("tests.t")
local paste = require("notedown.paste")

-- Pastes in a note with the cursor on a line (from 1). Returns the note, its folder and
-- the cursor's line.
local function pasted(lines, at, name)
  local folder = vim.fn.tempname()
  vim.fn.mkdir(folder, "p")
  t.open(lines)
  vim.api.nvim_buf_set_lines(0, 0, -1, false, lines) -- without the last blank one
  vim.cmd("silent keepalt file " .. folder .. "/rings.nd")
  vim.api.nvim_win_set_cursor(0, { at, 0 })
  local real = paste.clipboard
  paste.clipboard = function() return "picture", "png" end
  paste.paste(name)
  paste.clipboard = real
  return vim.api.nvim_buf_get_lines(0, 0, -1, false), folder, vim.api.nvim_get_current_line()
end

t.test("a pasted picture is saved next to the note and shown below the cursor", function()
  local lines, folder, line = pasted({ "a", "b" }, 1)
  t.eq(lines, { "a", ">> image", "images/rings-1.png", "<<", "b" })
  t.eq(line, ">> image", "for a caption")
  t.eq(vim.fn.readblob(folder .. "/images/rings-1.png"), "picture")
  t.eq(pasted({ "" }, 1, "cosets.png"), { ">> image", "images/cosets.png", "<<" }, "named")
end)

t.test("it goes after the code, output or table the cursor is in, and stays in a list item or callout", function()
  local new = { ">> image", "images/rings-1.png", "<<" }
  local function check(before, at, after, indent)
    local expected = vim.list_extend({}, before)
    for _, line in ipairs(new) do expected[#expected + 1] = (indent or "") .. line end
    t.eq(pasted(vim.list_extend(vim.list_extend({}, before), after), at), vim.list_extend(expected, after))
  end
  check({ ">> python", "x", "<<" }, 2, { "b" })
  check({ "| a |", "|--|", "| b |" }, 1, { "", "c" })
  check({ "- a" }, 1, { "- b" }, "  ")
  check({ "- a", "  >> python", "  x", "  <<" }, 3, { "- b" }, "  ")
  check({ ">> note", "a" }, 2, { "<<" })
end)

t.test("a picture that exists is never replaced", function()
  local _, folder = pasted({ "a" }, 1, "one")
  vim.fn.writefile({ "mine" }, folder .. "/images/one.png")
  local real, notify = paste.clipboard, vim.notify
  local said
  paste.clipboard, vim.notify = function() return "new", "png" end, function(text) said = text end
  paste.paste("one")
  paste.clipboard, vim.notify = real, notify
  t.eq(said, "notedown: images/one.png exists already")
  t.eq(vim.fn.readfile(folder .. "/images/one.png"), { "mine" })
end)
