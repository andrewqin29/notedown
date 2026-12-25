# notedown

notedown is a Neovim plugin that provides custom formatting for math and code. It supports LaTeX rendering, TikZ and mermaid diagrams, numbered theorems, video playback and code execution in the buffer. Images are drawn with the kitty graphics protocol and require a terminal that supports it.

![Typical usage of notedown](https://raw.githubusercontent.com/andrewqin29/notedown/media/demo/images/demo.webp)

## Gallery

A page of notes.

<p align="center">
  <img src="https://raw.githubusercontent.com/andrewqin29/notedown/media/demo/images/page.gif" width="75%" alt="A page of notes, with a title, a definition, formulas and an animation">
</p>

Raw and rendered text.

<p align="center">
  <img src="https://raw.githubusercontent.com/andrewqin29/notedown/media/demo/images/raw.png" width="75%" alt="A note as typed, beside its live preview">
</p>

A TikZ diagram and a table

<p align="center">
  <img src="https://raw.githubusercontent.com/andrewqin29/notedown/media/demo/images/diagrams.png" width="75%" alt="A TikZ diagram and a table">
</p>

A block of code, run in the note

<p align="center">
  <img src="https://raw.githubusercontent.com/andrewqin29/notedown/media/demo/images/run.gif" width="75%" alt="A block of code run in the note, then edited and run again">
</p>

Reading mode, with a video playing

<p align="center">
  <img src="https://raw.githubusercontent.com/andrewqin29/notedown/media/demo/images/animation.gif" width="75%" alt="Reading mode, with a video playing">
</p>

Various color themes are supported.

<p align="center">
  <img src="https://raw.githubusercontent.com/andrewqin29/notedown/media/demo/images/themes.png" width="75%" alt="One note in four themes: autumn, nord, sepia and paper">
</p>


## Install

With [lazy.nvim](https://github.com/folke/lazy.nvim):

```lua
{
  "andrewqin29/notedown",
  lazy = false,
}
```

`lazy = false` is for Neovim to know `.nd` files. The rest of notedown is only loaded when you open one.

In tmux, images also need `set -g allow-passthrough on` in `tmux.conf`.

Requires Neovim 0.11 or later, on Linux or macOS. The following features are optional and require additional packages:

| For                                    | Install                                                            |
| -------------------------------------- | ------------------------------------------------------------------ |
| any image: formulas, headings, ...     | [Ghostty](https://ghostty.org) or [kitty](https://sw.kovidgoyal.net/kitty/), ImageMagick 7, and `termguicolors` on |
| headings                               | fontconfig; the terminal's font, if it's installed on the system   |
| formulas and TikZ drawings             | `pdflatex` and Ghostscript; `tikz` and `tikz-cd` for drawings      |
| mermaid diagrams                       | [mermaid-cli](https://github.com/mermaid-js/mermaid-cli) and Google Chrome |
| videos                                 | `ffmpeg`                                                           |
| saving a PDF                           | Google Chrome or Chromium, and poppler                             |
| running code                           | the language's own program, such as `python3`                      |
| colors in code                   | [nvim-treesitter](https://github.com/nvim-treesitter/nvim-treesitter), with the language's parser |
| icons for languages                    | [nvim-web-devicons](https://github.com/nvim-tree/nvim-web-devicons) |
| completion of tags                     | [blink.cmp](https://github.com/saghen/blink.cmp) or [nvim-cmp](https://github.com/hrsh7th/nvim-cmp); `Ctrl-x Ctrl-o` works without |

Run `:checkhealth notedown` to see what's there and what's missing. Without any of these, or in another terminal,
notes still work: formulas, diagrams and pictures show as typed.

## First note

Save this as `first.nd` and open it in Neovim:

```
# My first note

Put the cursor on a line to see how it's typed: $e^{i\pi} = -1$.

>> python
print(6 * 7)
<<
```

`Shift-Enter` in the block of code runs it. `F1` shows what else you can write, and the commands.
[doc/example.nd](doc/example.nd) is a longer note to try things in, and the **[guide](doc/guide.md)** has everything.

## Use

Notedown files end in `.nd`. The tag `>>` is used for various formatting options. `>>` and a
specifier opens a tag, and `<<` closes it. 

### General tags

```
>> note
This is a note tag.
<<
```

![The tags note, tip, important, warning and caution, each in its own color](https://raw.githubusercontent.com/andrewqin29/notedown/media/demo/images/use-tag.png)

### Math

`$` puts LaTeX in a sentence, and `>> latex` puts it on lines of its own.

```
The roots of $ax^2 + bx + c$ add up to $-b/a$, because

>> latex
x = \frac{-b \pm \sqrt{b^2 - 4ac}}{2a}
<<
```

![A sentence with formulas, and the quadratic formula under it](https://raw.githubusercontent.com/andrewqin29/notedown/media/demo/images/use-math.png)

### Theorems

Theorems, lemmas and definitions are automatically numbered as they're written. `@` can be used to refer to one.

```
>> theorem Lagrange
If $H \leq G$ then $|H|$ divides $|G|$.
<<
>> proof
The cosets of $H$ partition $G$, and each has $|H|$ elements.
<<

By @lagrange, a group of order 7 has no subgroup of order 3.
```

![A theorem with its proof, and a sentence that refers to it](https://raw.githubusercontent.com/andrewqin29/notedown/media/demo/images/use-theorem.png)

### Code

Language-specific blocks of code can be added and executed. `Shift-Enter` runs it, and what it prints is kept in the note.

```
>> python
n = 12
print([d for d in range(1, n + 1) if n % d == 0])
<<
```

![Running a block of Python, changing a number in it and running it again](https://raw.githubusercontent.com/andrewqin29/notedown/media/demo/images/use-code.gif)

### Drawings

`>> tikz` and `>> mermaid` drawings are supported.

```
Every homomorphism from $G$ factors through a quotient of $G$:

>> tikz
\begin{tikzcd}
G \arrow[r, "\varphi"] \arrow[d] & H \\
G/\ker\varphi \arrow[ur, dashed]
\end{tikzcd}
<<
```

![A commutative diagram](https://raw.githubusercontent.com/andrewqin29/notedown/media/demo/images/use-drawing.png)

### Videos

`>> video` shows a video file. `Space` plays and pauses it.

```
The volume of a ball, one variable at a time:

>> video
sphere.mp4
<<
```

![A video of a small piece of a ball growing to fill it, beside the integral for its volume](https://raw.githubusercontent.com/andrewqin29/notedown/media/demo/images/use-video.gif)

### Live preview

`:live` splits the window in two: raw and live preview.

![A note as typed, with its table of contents open, beside its live preview](https://raw.githubusercontent.com/andrewqin29/notedown/media/demo/images/use-live.png)

## License

[MIT](LICENSE). notedown began as a fork of
[render-markdown.nvim](https://github.com/MeanderingProgrammer/render-markdown.nvim).
