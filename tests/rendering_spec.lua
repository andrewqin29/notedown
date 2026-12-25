-- Images and PDFs made with the real programs, which the other tests don't need. So these only run
-- with NOTEDOWN_RENDERING set, as one of the CI jobs has it:
--
--   NOTEDOWN_RENDERING=1 nvim --headless --clean -u tests/run.lua -- rendering
local t = require("tests.t")
if not vim.env.NOTEDOWN_RENDERING then return end

local convert = require("notedown.images.convert")
-- Not the images of the last run.
require("notedown.images.cache").DIR = vim.fn.tempname()

-- What fn(done) calls done with, waiting up to a minute.
local function wait(fn)
  local result
  fn(function(...) result = { ... } end)
  for _ = 1, 1200 do
    if result then return result end
    t.wait(50)
  end
  error("not done in a minute")
end

-- Makes an image and returns its path, or nil and the problem.
local function make(source)
  local path, _, start = convert.png(source, 80, { 80, 20 })
  t.ok(start, "it isn't made yet")
  local result = wait(start)
  return result[1] and path or nil, result[2]
end

for name, source in vim.spairs({
  ["a formula"] = { kind = "latex", text = "\\[\\int_0^1 x^2 \\, dx = \\frac{1}{3}\\]" },
  ["math in text"] = { kind = "inline", text = "\\phi: G \\to H" },
  ["a TikZ drawing"] = { kind = "tikz", text = "\\begin{tikzcd} A \\arrow[r, \"f\"] & B \\end{tikzcd}" },
  ["a mermaid diagram"] = { kind = "mermaid", text = "graph LR\nA[one] --> B[two]" },
  ["a heading"] = { kind = "heading", level = 1, text = "Groups [2]" },
  ["a picture"] = { kind = "picture", path = t.root .. "/tests/manual/picture.png" },
  ["a video's first frame"] = { kind = "video", path = t.root .. "/tests/manual/clip.mp4" },
}) do
  t.test(name .. " is drawn", function()
    local path, problem = source.path, nil
    if source.kind ~= "picture" then path, problem = make(source) end
    t.ok(path, problem)
    -- Not empty: its pixels differ. (The clip starts with a single color.)
    local result = wait(function(done)
      vim.system({ "magick", path, "-background", "gray50", "-flatten", "-format", "%w %h %[fx:standard_deviation]", "info:" }, { text = true },
        vim.schedule_wrap(function(out) done(out.stdout .. out.stderr) end))
    end)[1]
    local width, height, spread = result:match("^(%d+) (%d+) ([%d.e-]+)")
    t.ok(width and tonumber(width) > 5 and tonumber(height) > 5 and (source.kind == "video" or tonumber(spread) > 0.001), result)
  end)
end

t.test("a wrong formula and diagram say why", function()
  t.eq({ make({ kind = "latex", text = "\\[\\nope\\]" }) }, { nil, "LaTeX doesn't know \\nope" })
  local path, problem = make({ kind = "mermaid", text = "graph LR\nA[one --> B" })
  t.ok(not path and problem and problem ~= "", "a reason")
end)

t.test("the setting latex has macros for formulas, and is blamed for its own mistakes", function()
  local config = require("notedown.config")
  local function with(latex)
    local result
    t.with({ { config, "values", { latex = latex } } }, function()
      result = { make({ kind = "latex", text = "\\[\\Hom(A, B)\\]" }) }
    end)
    return result[1] ~= nil, result[2]
  end
  t.eq({ with("\\DeclareMathOperator{\\Hom}{Hom}") }, { true })
  t.eq({ with("\\nope") }, { false, "in the setting latex: LaTeX doesn't know \\nope" })
end)

t.test("a note is saved as a PDF, with its text and images", function()
  local buf = t.open({ "# Groups", "", "By @lagrange, $x^2$.", "", ">> theorem Lagrange", "The order divides.", "<<", "", ">> latex", "a = b", "<<",
    "", ">> mermaid", "graph LR", "A --> B", "<<" })
  local path = vim.fn.tempname() .. ".pdf"
  local result = wait(function(done) require("notedown.export").save(buf, path, nil, function(...) done(...) end) end)
  t.eq({ result[1], result[2] }, { nil, 0 })
  local text = wait(function(done)
    vim.system({ "pdftotext", "-layout", path, "-" }, { text = true }, vim.schedule_wrap(function(out) done(out.stdout) end))
  end)[1]
  for _, word in ipairs({ "Groups", "By Theorem 1", "The order divides." }) do t.ok(text:find(word, 1, true), word .. " in " .. text) end
end)
