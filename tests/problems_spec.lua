-- Why an image couldn't be made (images/problems.lua), and where that shows.
local t = require("tests.t")
local store = require("notedown.images.store")
local terminal = require("notedown.images.terminal")

-- Run fn with images shown, all of them failing.
local function failing(fn)
  local function failed() return { state = "failed", problem = "it's wrong" } end
  t.with({ { terminal, "supported", function() return true end }, { store, "get", failed }, { store, "made", failed } }, fn)
end

t.test("a block shows as typed with what's wrong under it, in a callout too", function()
  failing(function()
    t.open({ ">> latex", "x", "<<", "", ">> note", ">> tikz", "y", "<<", "<<" })
    local body = t.body()
    t.eq({ body[1], body[2], body[3], body[4], body[5] }, { ">> latex", "x", "<<", "✗ it's wrong", "" })
    t.ok(vim.tbl_contains(body, "▋ ✗ it's wrong"), table.concat(body, "\n"))
  end)
end)

t.test("math in text says what's wrong only with the cursor on it, in a table and a long line too", function()
  failing(function()
    local long = ("some words "):rep(12) .. "$z$"
    t.open({ "a $x$ b", "", "| a |", "|--|", "| b $y$ |", "", long, "" })
    local function said() return vim.tbl_contains(t.body(), "✗ it's wrong") end
    t.eq(said(), false)
    for _, row in ipairs({ 1, 5, 7 }) do
      t.rest(row)
      t.eq(said(), true, "row " .. row)
    end
    t.rest(9)
    t.eq(said(), false)
  end)
end)

t.test("LaTeX: a mistake in the setting latex isn't blamed on the formula", function()
  local log = "! Undefined control sequence.\nl.4 \\nope\n"
  local problems = require("notedown.images.problems")
  t.eq(problems.latex(log, "x", { text = "\\nope", last = 5 }), "in the setting latex: LaTeX doesn't know \\nope")
  t.eq(problems.latex(log, "x", { text = "", last = 3 }), "LaTeX doesn't know \\nope")
end)
