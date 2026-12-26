# Guide

Everything notedown does. The [README](../README.md) has how to install it and the basics, and
`:help` in a note is a summary.

- [The format](#the-format)
- [Commands](#commands)
- [Running code](#running-code)
- [Folding](#folding)
- [Themes](#themes)
- [PDFs](#pdfs)
- [How it's built](#how-its-built)
- [Tests](#tests)

## The format

| Write                                            | Shows                                                       |
| ------------------------------------------------ | ----------------------------------------------------------- |
| `>> note` … `<<`                                 | a callout (also `tip`, `important`, `warning`, `caution`)   |
| `>> theorem Name` … `<<`                         | a numbered block (below); `>> proof` … `<<`, a proof        |
| `@name`                                          | that theorem's number, and a link to it                     |
| `>> python` … `<<`                               | highlighted code, in any language (`js`, `rust`, `haskell`) |
| `>> output` … `<<`                               | what the code above it printed (below)                      |
| `>> latex` … `<<`                                | typeset formulas, one per line                              |
| `$\phi: G \to H$`                                | math in a line of text                                      |
| `>> mermaid` … `<<`                              | a mermaid diagram                                           |
| `>> tikz` … `<<`                                 | a TikZ drawing, or a `tikzcd` diagram                       |
| `>> image` … `<<`                                | a picture with its caption (below)                         |
| `>> video` … `<<`                                | a video file, played in the note                            |
| `>> boxed` … `<<`                                | its lines in a box (below)                                  |
| `>> title` … `<<`                                | the note's title, larger still and centered                 |
| `>> subtitle` … `<<`                             | the same, smaller, on its own or in a title                 |
| `#` `##`                                         | larger headings, drawn as images                            |
| `###` to `######`                                | headings on a colored bar                                   |
| `-` `1.` `>` `---`                               | bullets, numbers, quote bars, a line                        |
| `[x]` `[-]`                                      | a checked and an unchecked box (also after `-`)             |
| `*bold*` `_italic_` `==highlight==` `--struck--` | bold, italic, highlighted, struck through                   |
| `__underline__`                                  | underlined                                                  |
| `[text](address)`                                | a link (below)                                              |
| `[^label]`                                       | a numbered footnote (below)                                 |
| `--` `"quotes"` `1/2` `(c) 2026`                 | — “quotes” ½ ©                                              |

### Titles

`>> title boxed` puts the title in a box, and so does `>> boxed title`. A
subtitle can go in the title, and in its box:

```
>> title boxed
Abstract Algebra
>> subtitle
Fall 2026
<<
<<
```

### Boxes

`>> boxed` puts a box around its lines, which can have lists, checkboxes and quotes. It's as wide
as the longest one:

```
>> boxed
### The algorithm
1. Choose everything at random.
2. While some bad event happens, choose again.
<<
```

`boxed` after the tag of a formula, drawing, diagram, picture or video puts the image in a box
that fits it, as `>> latex boxed` or `>> image 40 left boxed "A caption"`. It can go before the
tag too: `>> boxed latex`. Callouts, theorems and code can't be boxed, and a `>> boxed` block can't
contain other blocks.

### Blocks in blocks

Callouts can hold other blocks, callouts too: each `<<` closes the innermost
block still open, so a formula in a note is `>> note`, its text, `>> latex`,
the formula, `<<`, then `<<`.

A block can go in a list item too, indented as far as the item's text, with its `<<`:

```
- The orbits partition the set:
  >> latex
  |S| = \sum |\text{orbit}|
  <<
```

`:autoindent` indents what's in each block by two spaces, so that it's easier to see where blocks
end while editing:

```
>> note
  Some text.
  >> latex
    x^2
  <<
<<
```

The note looks the same with and without them: they're left out when it's drawn, when code is run and in PDFs.
`:autoindent on` does it each time a note is saved, until `:autoindent off`. It's a
[setting](#settings), off at first.

### Theorems

Theorem blocks are `theorem`, `lemma`, `corollary`, `proposition` and `definition`,
with a name if you give one, and `example`, `problem` and `proof`. Of these three only
`problem` takes a name: `>> problem Dog` shows as "Problem: Dog".

```
>> theorem Lagrange
If $H \leq G$ then $|H|$ divides $|G|$.
<<
>> proof
By @left-coset, the cosets of $H$ partition $G$.
<<
```

One that starts right after another's `<<` is joined to it, as here; a blank line
between them keeps them apart. All but examples, problems and proofs are numbered, together,
within each `##` section, by the numbers typed in the headings: 3.2.1, 3.2.2, … in
`## 3.2 Lagrange's theorem`, and 1, 2, … in a note without them. `@left-coset` in the
text shows as "Definition 3.0.1", and `Enter` on it goes there. The label is the
name in lowercase, with dashes, or one of your own at the end of the first line:
`>> theorem First isomorphism theorem @iso`. `@3.0.1` works the same, but stays that
number when blocks added before it change the numbers; a name follows its theorem.

`@left-coset` works from other notes too, and shows as "Definition 3.0.1 (groups)", with the note's name.
`Enter` on it opens a popup with the theorem, its proof, and every line in your notes that refers to it.
`Enter` on one of those lines goes there, and on any other, to the theorem. `K` opens the popup for a
theorem in the same note. If two notes have the same label, it's the one in the nearest folder. The notes that are searched
are those in the same Git repository, or else in the note's folder and the ones in it.

A formula gets a number too if you give it a label. `@energy` then shows as "(3.2.1)":

```
>> latex @energy
E = mc^2
<<
```

Formulas have their own count, so a theorem can have the same number.

### While you write

With [blink.cmp](https://github.com/saghen/blink.cmp) or [nvim-cmp](https://github.com/hrsh7th/nvim-cmp), typing `>>` offers the
tags, and accepting one adds the `<<` after it. After `>> video` and
`>> image` it offers the words they take, and after an `@`, the note's theorems.
Without either, `Ctrl-x Ctrl-o` does. On Neovim 0.12 that can be as you type, with
`:set autocomplete complete+=o`.

Paragraphs are justified, a breadcrumb at the top of the window shows the
headings above the cursor, and the line under the cursor shows as typed. Images,
and the `<<` that ends a callout or code, wait until the cursor has rested on
them for 0.3 seconds, so the page doesn't jump as you move past. In insert mode
the whole block you're editing (paragraph, list, `>>` block) shows as typed, and
the rest of the note stays rendered.

`Enter` after a tag, as `>> note`, adds its `<<` and puts you on a line in between (`o` in
normal mode does too), unless the block is closed already. In a block of code, new lines are
indented by the rules nvim has for the language.

In a list, `Enter` starts the next item: the same bullet, the next number, or an
unchecked box (`o` in normal mode does too). `Tab` moves the item a level in and
`Shift-Tab` a level out, with the items under it, and the numbers follow. `Enter` in an
empty item moves it a level out, and at the outermost level ends the list.

Zoom with the terminal's own keys (`Ctrl +`, `Ctrl -` and `Ctrl 0` in Ghostty): formulas,
drawings, diagrams and headings are made again at the new size, so they stay sharp.

### Macros

The setting `latex` has your own macros and packages, for all formulas and TikZ drawings, also in PDFs:

```lua
latex = [[
  \usepackage{physics}
  \newcommand{\R}{\mathbb{R}}
  \DeclareMathOperator{\Hom}{Hom}
]],
```

It goes before `\begin{document}`. These are there already: `amscd`, `amsfonts`, `amsmath`, `amssymb`,
`mathtools` and `xcolor`, and in drawings `tikz` with `cd` and other libraries. If something in it is wrong, no formula can be typeset, and each says so.
Changing it makes all formulas again.

### Pictures

An `>> image` block holds the path of a picture, or its address on the web. After the tag
there can be a size, a side and a caption in quotes, or none of them:

```
>> image 40 left "The cosets of $H$ in *G*"
images/cosets.png
<<
```

- The size is a percentage of the text's width, from 1 to 100, larger than the file if need be.
  The picture always keeps its shape, so a tall one is narrower if it wouldn't fit in the
  window. Without a size it's shown at its own, up to 80% of the width and 20 rows.
- `left`, `right` or `center` is where it goes, with its caption. Without one it's in the center.

`:paste` adds the picture on the clipboard below the cursor, such as a screenshot. It's
saved in the `images` folder next to the note as `rings-1.png`, `rings-2.png` and so on in
`rings.nd`, or as `cosets.png` with `:paste cosets`. The clipboard is read with
wl-clipboard, or xclip on X11; macOS needs nothing more.

### Videos

A `>> video` block holds the path of a video file. `<Space>` with the cursor on
it plays and pauses. After the tag, `auto` plays it by itself, `loop` plays it
again when it ends, and `mute` plays it without its sound: `>> video auto loop`.
A size, a side and a caption work as in an `>> image` block:
`>> video loop 60 "The square turning by $r$"`. Without a caption, the name of its file shows.
It waits while it's off the screen, and is read again when its file changes, so a
[manim](https://www.manim.community) scene can be rendered again beside the note.
Over ssh only its first frame shows. The block's text shows above the video while
the cursor is on it.

### Tables

Tables are written as in markdown, without lining anything up:

```
| Group | Order |
|--|--:|
| *D₈* | 8 |
| $|G|$ | 6 |
```

`--:` aligns a column right and `:-:` centers it. Colons around the whole line, as
`:|--|--:|:`, center the table. A `|` in `$math$` is math; write
`\|` for one in text. In `` `code` `` it's code. A row with more cells than the heading
adds columns without one. A table wider than the window has its widest columns cut
short, with a `…`.

### Errors

When a formula, drawing, diagram, video or picture can't be shown, it shows as
typed with the reason under it: `✗ LaTeX doesn't know \fracc`. Math in a line of
text turns the color of an error, and says why while the cursor is on it.

### Mistakes

These are underlined, as Neovim's diagnostics: `]d` and `[d` go through them, and `Ctrl-w d` says what's wrong.

- Two theorems with the same label. A reference goes to the first.
- A reference to a theorem that isn't there, in a note that has some with a name.
- A link to a file or heading that isn't there, except to a note you haven't written yet.
- A block without its `<<`.

The setting `diagnostics` turns them off.

### Links

`Enter` on a link opens it, and `Ctrl-o` goes back. The address is a web page, or
the path of a file from the note's folder (or from `/` or `~`):

| Address               | Opens                                                    |
| --------------------- | -------------------------------------------------------- |
| `https://neovim.io`   | the browser                                              |
| `algebra/rings.nd`    | that note, or a new one if there's none, once it's saved |
| `rings.nd#Ideals`     | that note, at the heading                                |
| `#Ideals`             | the heading in this note                                 |
| `papers/galois.pdf`   | what the system opens PDFs with                          |

Links to web pages and other notes are underlined, and links to notes and headings that
aren't there are dimmed.

### Citations

With a BibTeX file `references.bib` in the note's folder, or in one above it, `@knuth` cites the source
with that key. It shows as "[1]", and the sources a note cites are listed at its end, also in PDFs.
`Enter` on a citation goes to it in the file. A theorem or formula with the same name comes first.

```bibtex
@book{knuth, author = {Knuth, Donald E.}, title = {The \TeX{}book}, publisher = {Addison-Wesley}, year = 1984}
```

### Footnotes

Footnotes are numbered by first use, with any label: `[^bits]` shows as ¹.
Their definitions, `[^bits]: text`, are kept at the end of the note: a stub
is added for each new label, and they're put in the order they're used (one `u`
undoes the edit and the change to the footnotes together). When a label is no
longer used, its stub is deleted if it's empty, and kept if you wrote text in it.
Indented lines under a definition are part of it. `\[^label]` shows as typed.

### What markdown does that notes don't

Markdown syntax the format replaces does nothing: `> [!NOTE]` callouts,
```` ``` ```` code blocks, `![pictures](...)`, `$$` math, setext headings, `**bold**`,
`~~struck~~`, `[ ]` boxes and `[x]` reference links (so `[G : H]` stays as
typed).

## Commands

| Command          | Does                                  |
| ---------------- | ------------------------------------- |
| `:help` or `F1`  | what to write and the commands, popup |
| `:toc`           | table of contents popup               |
| `:read`          | toggle reading mode                   |
| `:raw`           | toggle raw mode: the note as typed, which you can edit |
| `:live`          | toggle a live preview, on the left of the note as typed |
| `:live flip`     | swap the two                          |
| `:setwidth 100`  | text 100 columns wide, centered       |
| `:theme`         | colors for notes, from a list         |
| `:paste`         | add the clipboard's picture to the note; `:paste name` names its file |
| `:autoindent`    | indent what's in blocks; `:autoindent on` does it on each save, `off` stops it |
| `:config`        | all settings, in one file; `F1` there lists the defaults |
| `:export`        | save the note as a PDF                |
| `:Notedown`      | toggle rendering                      |
| `:Notedown read` | the same as `:read`, and so on for the others |

The short ones only work in notes. Elsewhere there's just `:Notedown`, as in `:Notedown config` or
`:Notedown theme winter`, so that they don't get in the way of your own or another plugin's. For mappings,
use it in notes too: `vim.keymap.set("n", "<leader>r", "<Cmd>Notedown read<CR>")`.

The least `:setwidth` takes is 96. `:setwidth 0` goes back to filling the window; the breadcrumb shows the
text's width. `:read` is in the note's own window, so a file tree or a split beside it stays
and can be used; `Esc` in the note leaves it. There the page glides: hold `j` or `k`, or
use `Ctrl-d`, the mouse wheel, `G`, a search or a link. In a note `:help` on its own is notedown's; `:help topic` is still
nvim's help.

`:live` splits the note's window in two: the note as typed, and a preview that follows as you type. They're
beside each other in a wide window, and one above the other in a tall one. `:live flip` swaps
them, until nvim is closed. Moving in either moves both. The preview can be scrolled and its links followed, but not edited; `Esc` in it goes back to editing.

## Settings

They're all in one file, `notedown.lua` in Neovim's config folder (`~/.config/nvim`):

```lua
return {
  -- OPENING NOTES
  -- how notes open: "normal", "raw", "read" or "live"
  mode = "live",
  -- one from :theme, which changes this too
  theme = "winter",
  ...
}
```

`:config` opens it, and makes it the first time, with every setting as it is now. After an update it adds
the ones that are new. A setting that isn't in the file has its default. `F1` in the file lists the
defaults. Saving it applies the settings right away, and tells what's wrong if there's a mistake: that setting keeps its default. `:theme` and `:autoindent on` change their
line in the file. If they can't, as when code in it works out the value, they only change it until Neovim
closes, and say so.

They can also be in your Neovim config, as `opts = { theme = "winter" }` for lazy.nvim or
`require("notedown").setup({ theme = "winter" })`. If a setting is in both, the one in `notedown.lua` counts, as
that's the one `:theme` changes.

| Setting         | Default     | What it does |
| --------------- | ----------- | ------------ |
| `mode`          | `"normal"`  | how notes open: `"normal"`, `"raw"`, `"read"` or `"live"` |
| `theme`         | `"default"` | one from `:theme` |
| `width`         | `0`         | columns of text, centered, as with `:setwidth`; 0 fills the window |
| `justify`       | `true`      | straight right edges for paragraphs |
| `breadcrumb`    | `true`      | the current headings, at the top of the window |
| `smooth_scroll` | `true`      | scroll smoothly in reading mode and the live preview |
| `heading_font`  | `"auto"`    | the font of large headings; `"auto"` is the terminal's |
| `heading_sizes` | `{ 1.5, 1.25 }` | how large `#` and `##` are, compared to the text |
| `title_size`    | `2.25`      | how large `>> title` is, compared to the text; subtitles follow it |
| `colors`        | `{}`        | [colors to change](#colors) in the theme |
| `autoindent`    | `false`     | indent what's in blocks on each save |
| `diagnostics`   | `true`      | underline [mistakes](#mistakes) |
| `bibliography` | `"references.bib"` | the BibTeX file for citations, in the note's folder or above it |
| `live_side`     | `"left"`    | the side of the live preview, or `"right"` |
| `latex`         | `""`        | [your own macros and packages](#macros) for formulas and drawings |
| `image_folder`  | `"images"`  | where `:paste` and plots save pictures, from the note's folder |
| `tmux_passthrough` | `false`  | in tmux, turn on `allow-passthrough` for the pane, which images need |
| `image_width`   | `80`        | the widest a picture is if its tag has no size, in % of the text |
| `run`           | `{}`        | your own commands for [running code](#running-code) |
| `run_timeout`   | `60`        | seconds until a program is stopped |
| `fold_output`   | `15`        | outputs with more lines than this start folded |
| `export_folder` | `"."`       | where `:export` saves, from the note's folder |

A note that a session brings back opens as usual, whatever `mode` is, and a new one isn't opened to read.

## Running code

`Shift-Enter` in a `>>` code block runs it, and again while it's running stops it. What it
prints goes in the note right under it, in place of what the last run did. A block that can be
run says so next to its language:

```
>> python
print(6 * 7)
<<
>> output
42
<<
```

Each block is a whole program, run in the note's folder with your own permissions: there's
no sandbox, so read code from others before running it. Nothing runs by itself. A run is
stopped after 60 seconds (the setting `run_timeout`), and the first 200 lines are kept. `Enter` folds the output, and one
over 15 lines starts folded.

Python, JavaScript, TypeScript, shell, Lua, Ruby, Perl, PHP, R, Julia, Octave, OCaml, Haskell, Elixir,
Lisp, Scala, Dart, Swift, Go, Java, C, C++, Rust, Zig and Nim run if their own programs are installed
(`:checkhealth notedown` lists which). To run one another way, or add one, by its filetype, in the [settings](#settings):

```lua
run = {
  python = { "uv", "run", "$FILE" },
  c = { { "clang", "-O2", "$FILE", "-o", "$OUT" }, { "$OUT" } }, -- each once the one before is done
},
```

An output can't be edited, only deleted whole: `dd` on its `output` line.

Plots go under the output, each in an `>> image` block, and the next successful run replaces them. In Python,
that's what `plt.show()` does with matplotlib. In any language, it's every picture the code saves in
the folder `$NOTEDOWN_PLOTS`, such as in R:

```r
png(file.path(Sys.getenv("NOTEDOWN_PLOTS"), "a.png")); plot(cars)
```

A width, side or caption you add to one stays when you run the code again. The files are in the
setting `image_folder`, named like `images/note-plot-1f2e3d4c.png`. Old files stay on disk.
If a run fails, stops or can't save its pictures, the previous plots stay in the note too.
The note needs a file for plots, so save a new one first.

Packages are the ones already installed for the language. A block can also say what it needs:

- Python: the `.venv` in the note's folder or over it, if there is one. A block that starts with
  the lines below runs with [uv](https://docs.astral.sh/uv/), which downloads what's listed:

  ```
  # /// script
  # dependencies = ["numpy"]
  # ///
  ```

- OCaml: `#require "stdio";;` at the top, for a package installed with opam (it needs `ocamlfind`).
- JavaScript and TypeScript: the `node_modules` in the note's folder or over it.

`Shift-Enter` needs a terminal that tells it from `Enter`, as Ghostty and kitty do.

## Folding

`Enter` anywhere in a proof, an example, a problem or an output folds it to its first line, and `Enter` on that
line unfolds it. A search or a link into a folded one opens it.

## Themes

`:theme` (or `:themes`) lists color themes for notes in the middle of the screen: `j` and `k` show each
one on the note, `Enter` keeps it, and `Esc` goes back. `:theme winter` turns one on
directly. Only notes change, not the rest of Neovim, and the one you keep is on again
the next time. They are Default (your colorscheme's colors), Winter, Spring, Summer,
Autumn, Paper, Sepia, Nord and Print, which is black, white and grays.

A `>> tikz` drawing made for a dark page, with `fill=darkgray` or labels in `white`, has its
black, white and grays turned around on a light one.

To make your own, put a file of colors in `~/.config/nvim/lua/notedown/themes/`; two
colors are enough. See [themes/README.md](../lua/notedown/themes/README.md).

### Colors

The [setting](#settings) `colors` changes some of the colors in whichever theme is on, also the default one. It
takes the names that theme files use, which are listed in [themes/README.md](../lua/notedown/themes/README.md):

```lua
colors = {
  link = "#88aaff",
  headings = { "#ffcc00", [3] = "#c0a0ff" }, -- # and ###
},
```

What follows from a color changes with it, such as a callout's background. A PDF in the Print theme keeps its
own colors.

Colors are highlight groups ([highlights.lua](../lua/notedown/highlights.lua)) that a colorscheme
can set.

Headings, titles and theorem names are drawn in the terminal's font, which has to be installed on the
system too. Without it, or over ssh, they're in JetBrains Mono or else the system's monospace
font. The [setting](#settings) `heading_font` has them in another.

`:checkhealth notedown` tells which one is used.

## PDFs

`:export` asks where to save the note as a PDF. Type a path, from the note's folder or
from `/` or `~`: folders and PDFs that match show under it, and `Tab` completes. `↑` and
`↓` choose its colors: Print, for a printer without color, or the theme you're using. `Enter`
saves it, and `Esc` closes.

The text can be selected and searched, links and references work, and the headings are the
PDF's outline. Folded proofs and outputs are open in it, a video is one frame of it, and what can't be
shown is as typed.

## How it's built

`lua/notedown/init.lua` lists the parts. `render.lua` draws each note: every
part returns marks (extmarks) for the whole buffer after a change, and the
marks on the cursor's line give way so it shows as typed. `images/` finds the
note's images, makes each into a PNG and has the terminal show it. The PNGs are
kept in `stdpath("cache")/notedown`, up to 128 MB: past that, the ones shown
longest ago are deleted.

The notes and pictures of the README are on the [media](https://github.com/andrewqin29/notedown/tree/media) branch, so
that installing notedown doesn't download them.

## Releases

[CHANGELOG.md](../CHANGELOG.md) has what changed. To release a version, give it its date there, then tag the commit, as
`git tag v1.0.0`, and push the tag. With `version = "*"`, lazy.nvim keeps to releases.

## Tests

```sh
nvim --headless --clean -u tests/run.lua               # all
nvim --headless --clean -u tests/run.lua -- toc        # names containing "toc"
nvim --headless --clean -u tests/run.lua -- --update   # rewrite the snapshots
nvim --headless --clean -u tests/run.lua -- --jobs 1   # all, one at a time
```

They need only Neovim. To also draw real formulas, diagrams and PDFs, with the programs for them installed:
`NOTEDOWN_RENDERING=1 nvim --headless --clean -u tests/run.lua -- rendering`.

The other tests of rendering compare the screen and marks with
`tests/snapshots/`, drawn from `tests/fixtures/`; review a snapshot's diff
before committing it. How images look in the terminal can't be checked headless: open
`tests/manual/images.nd` in Ghostty or kitty and go through it.

[luacheck](https://github.com/lunarmodules/luacheck) finds unused and undefined names: `luacheck .`,
which CI runs too.
