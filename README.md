# notedown

A note format for Neovim, built on markdown and rendered in the buffer. Notes are
`.nd` files; markdown files are left as they are.

Early development: expect changes.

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
| `>> video` … `<<`                                | a video file, played in the note                            |
| `>> boxed` … `<<`                                | its lines in a box                                          |
| `>> title` … `<<`                                | the note's title, larger still and centered                 |
| `>> subtitle` … `<<`                             | the same, smaller, on its own or in a title                 |
| `#` `##`                                         | larger headings, drawn as images                            |
| `###` to `######`                                | headings on a colored bar                                   |
| `-` `1.` `>` `---`                               | bullets, numbers, quote bars, a line                        |
| `[x]` `[-]`                                      | a checked and an unchecked box (also after `-`)             |
| `*bold*` `_italic_` `==highlight==` `--struck--` | bold, italic, highlighted, struck through                   |
| `__underline__`                                  | underlined                                                  |
| `![caption](picture.png)`                        | the picture, centered, with its caption                     |
| `[text](address)`                                | a link (below)                                              |
| `[^label]`                                       | a numbered footnote (below)                                 |
| `--` `"quotes"` `1/2` `(c) 2026`                 | — “quotes” ½ ©                                              |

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

Theorem blocks are `theorem`, `lemma`, `corollary`, `proposition` and `definition`,
with a name if you give one, and `example` and `proof`, without:

```
>> theorem Lagrange
If $H \leq G$ then $|H|$ divides $|G|$.
<<
>> proof
By @left-coset, the cosets of $H$ partition $G$.
<<
```

One that starts right after another's `<<` is joined to it, as here; a blank line
between them keeps them apart. All but examples and proofs are numbered, together,
within each `##` section, by the numbers typed in the headings: 3.2.1, 3.2.2, … in
`## 3.2 Lagrange's theorem`, and 1, 2, … in a note without them. `@left-coset` in the
text shows as "Definition 3.0.1", and `Enter` on it goes there. The label is the
name in lowercase, with dashes, or one of your own at the end of the first line:
`>> theorem First isomorphism theorem @iso`. `@3.0.1` works the same, but stays that
number when blocks added before it change the numbers; a name follows its theorem.

With [blink.cmp](https://github.com/saghen/blink.cmp), typing `>>` offers the
tags, and accepting one adds the `<<` after it. After `>> video` it offers `auto`,
`loop` and `mute`, and after an `@`, the note's theorems.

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

A `>> video` block holds the path of a video file. `<Space>` with the cursor on
it plays and pauses. After the tag, `auto` plays it by itself, `loop` plays it
again when it ends, and `mute` plays it without its sound: `>> video auto loop`.
It waits while it's off the screen, and is read again when its file changes, so a
[manim](https://www.manim.community) scene can be rendered again beside the note.
Over ssh only its first frame shows. The block's text shows above the video while
the cursor is on it.

Tables are written as in markdown, without lining anything up:

```
| Group | Order |
|--|--:|
| *D₈* | 8 |
| $|G|$ | 6 |
```

`--:` aligns a column right and `:-:` centers it. A `|` in `$math$` is math; write
`\|` for one in text. In `` `code` `` it's code. A row with more cells than the heading
adds columns without one. A table wider than the window has its widest columns cut
short, with a `…`.

When a formula, drawing, diagram, video or picture can't be shown, it shows as
typed with the reason under it: `✗ LaTeX doesn't know \fracc`. Math in a line of
text turns the color of an error, and says why while the cursor is on it.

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

Footnotes are numbered by first use, with any label: `[^bits]` shows as ¹.
Their definitions, `[^bits]: text`, are kept at the end of the note: a stub
is added for each new label, and they're put in the order they're used (one `u`
undoes the edit and the change to the footnotes together). When a label is no
longer used, its stub is deleted if it's empty, and kept if you wrote text in it.
Indented lines under a definition are part of it. `\[^label]` shows as typed.

Markdown syntax the format replaces does nothing: `> [!NOTE]` callouts,
```` ``` ```` code blocks, `$$` math, setext headings, `**bold**`,
`~~struck~~`, `[ ]` boxes and `[x]` reference links (so `[G : H]` stays as
typed).

## Commands

| Command          | Does                                  |
| ---------------- | ------------------------------------- |
| `:help` or `F1`  | what to write and the commands, popup |
| `:toc`           | table of contents popup               |
| `:read`          | toggle reading mode                   |
| `:raw`           | toggle raw mode: the note as typed, which you can edit |
| `:setwidth 100`  | text 100 columns wide, centered       |
| `:theme`         | colors for notes, from a list         |
| `:export`        | save the note as a PDF                |
| `:Notedown`      | toggle rendering                      |

The least `:setwidth` takes is 96. `:setwidth 0` goes back to filling the window; the breadcrumb shows the
text's width. `:read` is in the note's own window, so a file tree or a split beside it stays
and can be used; `Esc` in the note leaves it. There the page glides: hold `j` or `k`, or
use `Ctrl-d`, the mouse wheel, `G`, a search or a link. In a note `:help` on its own is notedown's; `:help topic` is still
nvim's help.

## Install

With [lazy.nvim](https://github.com/folke/lazy.nvim):

```lua
{
  "andrewqin29/notedown",
  lazy = false,
  dependencies = {
    "nvim-treesitter/nvim-treesitter",
    "nvim-tree/nvim-web-devicons",
  },
}
```

It loads at startup because it's what tells Neovim that `.nd` files are notes. There is nothing to configure; colors are
highlight groups (`lua/notedown/highlights.lua`) that a colorscheme can set.

## Requirements

- Neovim 0.11+, nvim-treesitter with the `markdown` and `markdown_inline`
  parsers. `>>` code is colored by its language's parser if you have it, or else
  by the syntax file Neovim comes with.
- Images (formulas, diagrams, headings, pictures): a terminal with kitty's
  graphics protocol (Ghostty, kitty), `termguicolors`, and ImageMagick.
- Formulas: `pdflatex` and Ghostscript, and for `>> tikz` the LaTeX packages
  `tikz` and `tikz-cd`.
- Diagrams: [mermaid-cli](https://github.com/mermaid-js/mermaid-cli) (`mmdc`)
  and Google Chrome.
- `:export`: Google Chrome or Chromium, and `pdftocairo` (poppler).
- Videos: `ffmpeg`, on Linux or macOS.
- Completion: [blink.cmp](https://github.com/saghen/blink.cmp) (optional).

`:checkhealth notedown` says what's missing.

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
no sandbox, so read code from others before running it. Nothing runs by itself. A run is stopped after 60 seconds, and the first 200 lines
are kept. `Enter` folds the output, and one over 15 lines starts folded.

Python, JavaScript, TypeScript, shell, Lua, Ruby, Perl, PHP, R, Julia, Octave, OCaml, Haskell, Elixir,
Lisp, Scala, Dart, Swift, Go, Java, C, C++, Rust, Zig and Nim run if their own programs are installed
(`:checkhealth notedown` lists which). To run one another way, or add one, by its filetype:

```lua
vim.g.notedown_run = {
  python = { "uv", "run", "$FILE" },
  c = { { "clang", "-O2", "$FILE", "-o", "$OUT" }, { "$OUT" } }, -- each once the one before is done
}
```

An output can't be edited, only deleted whole: `dd` on its `output` line.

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

`Enter` anywhere in a proof, an example or an output folds it to its first line, and `Enter` on that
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
colors are enough. See [themes/README.md](lua/notedown/themes/README.md).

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
kept in `stdpath("cache")/notedown`, up to 20 MB: past that, the ones shown
longest ago are deleted.

## Tests

```sh
nvim --headless --clean -u tests/run.lua               # all
nvim --headless --clean -u tests/run.lua -- toc        # names containing "toc"
nvim --headless --clean -u tests/run.lua -- --update   # rewrite the snapshots
```

They need only Neovim. Rendering tests compare the screen and marks with
`tests/snapshots/`, drawn from `tests/fixtures/`; review a snapshot's diff
before committing it. Images can't be checked headless: open
`tests/manual/images.nd` in Ghostty or kitty and go through it.

## To do

Polish:

- [x] Errors: when a formula, drawing, diagram or video fails, say why under its
      block
- [x] Math in `#` and `##` headings, typeset
- [x] Inline code in callouts keeps its background
- [x] No blank rows under an image whose text is wider than the window
- [x] Paragraphs with inline math fill their lines, instead of wrapping early
- [x] Saved images are kept under 20 MB, with LRU cache eviction

Missing, from render-markdown.nvim:

- [x] Tables: borders and aligned columns
- [x] Links: `Enter` opens web pages, notes and headings
- [x] Completion of `>>` tags
- [x] `>>` code in any language, not only six

New:

- [x] Theorem blocks: `>> theorem Lagrange`, also `definition`, `lemma`, `proof`
      (ending in □) and `example`, numbered, with references (`@lagrange`) that
      show as "Theorem 3.2.1" and jump there
- [x] Folding of proofs and examples
- [x] Running code blocks, with the output under them
- [x] `:export` to PDF
- [x] Themes for notes (`:theme`), each a file of colors, so anyone can add one
- [x] `>> title` and `>> subtitle`, large and centered in a color of their own

Before release:

- [ ] Furnish this README, in this order:
  - About: what notedown is and does, in 2 or 3 sentences
  - Gallery: about six images and videos that show it off
  - Install: how to install it
  - Use: a concise guide to using it
  - To do: what's planned and not done yet
  - License: as it is now

## License

MIT. notedown began as a fork of
[render-markdown.nvim](https://github.com/MeanderingProgrammer/render-markdown.nvim)
