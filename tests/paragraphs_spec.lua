-- Paragraphs with inline math that wrap (paragraphs.lua), and images whose text is
-- wider than the window (images/layout.lua), with a pretend terminal.
local t = require("tests.t")
local store = require("notedown.images.store")
local terminal = require("notedown.images.terminal")

local PICTURE = t.root .. "/tests/manual/picture.png"
local MATH = "$\\operatorname{im}(\\varphi) \\cong G / \\ker(\\varphi)$" -- shown 6 columns wide
local WORDS = "some words of text that go on "

-- Run fn with images shown, all math being 6 columns wide, or not made with
-- making.
local function with_math(fn, making)
  local supported, write, get, made = terminal.supported, terminal.write, store.get, store.made
  terminal.supported = function() return true end
  terminal.write = function() end
  local cell = terminal.cell()
  local image = { id = 9000, kind = "inline", state = making and "making" or "ready", width = 6 * cell.width,
    height = cell.height, sent = {}, bytes = 0, file = PICTURE }
  local function pretend(real)
    return function(source, ...)
      if source.kind == "inline" then return image end
      return source.kind == "picture" and real(source, ...) or { state = "making" }
    end
  end
  store.get, store.made = pretend(get), pretend(made)
  local ok, err = pcall(fn)
  terminal.supported, terminal.write, store.get, store.made = supported, write, get, made
  if not ok then error(err, 0) end
end

-- The screen, with an M for each cell of an image.
local function body()
  return vim.tbl_map(function(line)
    return (vim.fn.substitute(line, "\\%U10EEEE\\Z", "M", "g"):gsub("M[\204\205][\128-\191][\204\205][\128-\191]", "M"))
  end, t.body())
end

t.test("a paragraph with math fills its lines, justified, by what shows", function()
  with_math(function()
    t.open({ "before", "", WORDS .. MATH .. ", " .. WORDS .. MATH .. ". " .. WORDS .. WORDS .. "end", "", "after" })
    local lines = body()
    local text = table.concat(lines, "\n")
    t.eq({ lines[1], lines[2], lines[5], lines[6], lines[7] }, { "before", "", "", "after", nil }, text)
    t.eq(vim.api.nvim_strwidth(lines[3]), 79, text)
    t.ok(lines[3]:find("MMMMMM, ", 1, true), text)
    t.ok(not text:find("$", 1, true), text)
  end)
end)

t.test("with the cursor on it, it shows as typed, and the lines around it stay", function()
  with_math(function()
    local long = WORDS .. MATH .. ", " .. WORDS .. WORDS .. "end"
    t.open({ "before", "", long, long, "", "after" })
    t.rest(4)
    local text = table.concat(body(), "\n")
    t.ok(text:find("MMMMMM", 1, true) and text:find("\\operatorname", 1, true), text)
    t.ok(text:find("^before\n\nsome"), text)
    t.ok(text:find("end\n\nafter$"), text)
    t.cursor(6)
    t.ok(not table.concat(body(), "\n"):find("$", 1, true))
  end)
end)

t.test("a long list item with math goes on under its text, after its bullet", function()
  with_math(function()
    t.open({ "- short", "- " .. WORDS .. MATH .. " " .. WORDS .. WORDS .. "end", "- [x] " .. WORDS .. MATH .. " " .. WORDS .. WORDS .. "end", "- [x] short" })
    local lines = body()
    local text = table.concat(lines, "\n")
    local bullet = lines[1]:match("^(.-)short")
    t.eq(lines[2]:sub(1, #bullet), bullet, text)
    t.eq(lines[3]:match("^ *"), (" "):rep(vim.api.nvim_strwidth(bullet)), text)
    local box = lines[6]:match("^(.-)short")
    t.eq(lines[4]:sub(1, #box + 4), box .. "some", text)
    t.eq(#lines, 6, text)
  end)
end)

t.test("in a callout it's after the bar, by the callout's title if nothing else", function()
  with_math(function()
    t.open({ ">> note", WORDS .. MATH .. " " .. WORDS .. WORDS .. "end", "<<" })
    local lines = body()
    t.ok(lines[2]:find("^▋ some") and lines[3]:find("^▋ %S"), table.concat(lines, "\n"))
  end)
end)

t.test("math still being made shows as typed, and bold and links as ever", function()
  with_math(function()
    t.open({ "", WORDS .. "*bold* [link](x.nd) " .. MATH .. " " .. WORDS .. WORDS .. "end" })
    local text = table.concat(body(), "\n")
    t.ok(text:find("bold +link +%$"), text)
  end, true)
end)

t.test("left as it was: math in a line that fits, with a picture, or with nothing beside it to go by", function()
  with_math(function()
    local long = WORDS .. MATH .. " " .. WORDS .. WORDS .. "end"
    for _, lines in ipairs({ { "", "a " .. MATH .. " b" }, { "", long .. " ![a](" .. PICTURE .. ")" } }) do
      local buf = t.open(lines)
      local groups = require("notedown.paragraphs").find(buf, require("notedown.blocks").scan(buf), 80, function() end)
      t.eq(#groups, 0, lines[2])
    end
  end)
end)

t.test("a picture whose text is wider than the window has no blank rows, and its caption wraps", function()
  with_math(function()
    local caption = WORDS .. WORDS .. WORDS .. WORDS .. "end"
    local function rows(lines)
      t.open(lines)
      local at = {}
      for i, line in ipairs(body()) do
        if line:find("M", 1, true) then at[#at + 1] = i end
      end
      return at, body()
    end
    local at, lines = rows({ "before", "", "![" .. caption .. "](" .. PICTURE .. ")", "", "after" })
    t.eq({ at[1], at[#at] - at[1] + 1 }, { 3, #at })
    t.eq({ lines[at[#at] + 3], lines[at[#at] + 4] }, { "", "after" }, table.concat(lines, "\n"))
    -- (by the line after it, or with neither under its text as before)
    at = rows({ "before", "![" .. caption .. "](" .. PICTURE .. ")", "", "after" })
    t.eq(at[1], 2)
    at = rows({ "before", "![" .. caption .. "](" .. PICTURE .. ")", "after" })
    t.ok(at[1] > 2)
  end)
end)
