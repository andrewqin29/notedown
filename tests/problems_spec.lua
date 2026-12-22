-- Why an image couldn't be made (images/problems.lua), and where that shows.
local t = require("tests.t")
local problems = require("notedown.images.problems")
local store = require("notedown.images.store")
local terminal = require("notedown.images.terminal")

t.test("LaTeX's errors in plain words, others as it puts them", function()
  for _, case in ipairs({
    { "! Undefined control sequence.\n<argument>  \\fracc \n    {a}{b}", "\\fracc{a}{b}", "LaTeX doesn't know \\fracc" },
    { "! Missing } inserted.", "\\sqrt{a \\} %}", "a } is missing" },
    { "! Too many }'s.", "a}", "there's a } too many" },
    { "! LaTeX Error: Environment alined undefined.", "x", "LaTeX doesn't know the environment alined" },
    { "! LaTeX Error: \\begin{cases} on input line 4 ended by \\end{gather*}.", "x", "\\begin{cases} has no \\end{cases}" },
    { "! Extra }, or forgotten \\right.", "\\left( x", "a \\left has no \\right" },
    { "! Package tikz Error: Giving up on this path. Did you forget a semicolon?.", "x", "Did you forget a semicolon?" },
    { "! Package pgfkeys Error: I do not know the key '/tikz/bleu' and I am going to ignore it.", "x", "TikZ doesn't know bleu" },
    { "x\n! LaTeX Error: Something odd.\nmore", "x", "LaTeX: Something odd" },
    { "", "x", "LaTeX couldn't typeset it" },
  }) do
    t.eq(problems.latex(case[1], case[2]), case[3])
  end
end)

t.test("a diagram's error is the line it can't read", function()
  t.eq(problems.mermaid("Error: Parse error on line 4:\n...", "graph LR\n  A --> \n"), "can't read line 2: A -->")
  t.eq(problems.mermaid("Error: Could not find Chrome\n at x", "graph LR"), "mermaid: Could not find Chrome")
end)

-- Run fn with images shown, all of them failing.
local function failing(fn)
  local supported, get, made = terminal.supported, store.get, store.made
  terminal.supported = function() return true end
  store.get = function() return { state = "failed", problem = "it's wrong" } end
  store.made = store.get
  local ok, err = pcall(fn)
  terminal.supported, store.get, store.made = supported, get, made
  if not ok then error(err, 0) end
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

t.test("not under a heading", function()
  failing(function()
    t.open({ "# Title" })
    t.eq(vim.tbl_contains(t.body(), "✗ it's wrong"), false)
  end)
end)

t.test("a formula, drawing or diagram shown as typed keeps its backslashes and marks", function()
  for _, tag in ipairs({ "latex", "tikz", "mermaid", "python" }) do
    t.open({ "text", "", ">> " .. tag, "\\{\\, *x* \\,\\} \\\\", "[a](b)", "<<", "", "end" })
    local text = table.concat(t.body(), "\n")
    t.ok(text:find("\\{\\, *x* \\,\\} \\\\", 1, true) and text:find("[a](b)", 1, true), tag .. "\n" .. text)
  end
end)
