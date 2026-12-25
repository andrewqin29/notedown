-- Exporting to Markdown and Quarto (export_markdown.lua).
local t = require("tests.t")

local function convert(name, lines) return (require("notedown.export_markdown").convert(t.scratch(lines), "/tmp/" .. name)) end

t.test("text in GitHub's Markdown: styles, line breaks, code and lists", function()
  t.eq(convert("a.md", { "# Head", "*bold* _it_ `*x*` $a*b*c$", "--gone-- costs $5, [a](b.nd#c)", "- [-] do", "> q", "text" }), {
    "# Head", "", "**bold** *it* `*x*` $a*b*c$  ", "~~gone~~ costs \\$5, [a](b.md#c)", "", "- [ ] do", "", "> q", "", "text" })
end)

local NOTE = { ">> theorem Big @big", "By @e.", ">> latex @e", "x", "<<", "<<", ">> proof", "See @big.", "<<", ">> tip Read", "y", "<<" }

t.test("theorems, formulas and callouts in both", function()
  t.eq(convert("a.md", NOTE), { '> <a id="big"></a>**Theorem 1 (Big).**', ">", "> By [(1)](#e).", ">", '> <a id="e"></a>', ">", "> $$",
    "> x \\tag{1}", "> $$", "", "> *Proof.*", ">", "> See [Theorem 1](#big). □", "", "> [!TIP]", "> **Read**", ">", "> y" })
  t.eq(convert("a.qmd", NOTE), { "::: {#thm-big}", "## Big", "", "By @eq-e.", "", "$$", "x", "$$ {#eq-e}", ":::", "", "::: {.proof}",
    "See @thm-big.", ":::", "", "::: {.callout-tip}", "## Read", "", "y", ":::" })
end)
