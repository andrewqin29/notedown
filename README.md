# notedown

notedown is a Neovim plugin that provides custom formatting for math and code. It supports LaTeX rendering, TikZ and mermaid diagrams, numbered theorems, video playback and code execution in the buffer. Images are drawn with the kitty graphics protocol, in a terminal that supports it.

![Typical usage of notedown](demo/images/demo.webp)

## Gallery

A page of notes, with a title, a definition, formulas and an animation

![A page of notes, with a title, a definition, formulas and an animation](demo/images/page.gif)

The same text as typed, and as shown

![The same text as typed, and as shown](demo/images/raw.png)

A TikZ diagram and a table

![A TikZ diagram and a table](demo/images/diagrams.png)

A block of code, run in the note

![A block of code, run in the note](demo/images/run.png)

Reading mode, with a video playing

![Reading mode, with a video playing](demo/images/animation.png)

One note in four themes: autumn, nord, sepia and paper

![One note in four themes: autumn, nord, sepia and paper](demo/images/themes.png)


## Install

With [lazy.nvim](https://github.com/folke/lazy.nvim):

```lua
{
  "andrewqin29/notedown",
  lazy = false,
}
```

Requires Neovim 0.11 or later. The following features are optional and require additional packages:

| For                                    | Install                                                            |
| -------------------------------------- | ------------------------------------------------------------------ |
| any image: formulas, headings, ...     | [Ghostty](https://ghostty.org) or [kitty](https://sw.kovidgoyal.net/kitty/), ImageMagick, and `termguicolors` on |
| headings                               | fontconfig; the terminal's font, if it's installed on the system   |
| formulas and TikZ drawings             | `pdflatex` and Ghostscript; `tikz` and `tikz-cd` for drawings      |
| mermaid diagrams                       | [mermaid-cli](https://github.com/mermaid-js/mermaid-cli) and Google Chrome |
| videos                                 | `ffmpeg`                                                           |
| saving a PDF                           | Google Chrome or Chromium, and poppler                             |
| running code                           | the language's own program, such as `python3`                      |
| colors in code                   | [nvim-treesitter](https://github.com/nvim-treesitter/nvim-treesitter), with the language's parser |
| icons for languages                    | [nvim-web-devicons](https://github.com/nvim-tree/nvim-web-devicons) |
| completion of tags                     | [blink.cmp](https://github.com/saghen/blink.cmp)                   |

run `:checkhealth notedown` for more info.

## Use

Notedown files end in `.nd`. The tag `>>` is used for various formatting options. `>>` and a
specifier opens a tag, and `<<` closes it. 

### General tags

```
>> note
A note can hold math, such as $e^{i\pi} = -1$, and other tags.
<<
```

![The tags note, tip, important, warning and caution, each in its own color](demo/images/use-tag.png)

### Math

`$` puts LaTeX in a sentence, and `>> latex` puts it on lines of its own.

```
The roots of $ax^2 + bx + c$ add up to $-b/a$, because

>> latex
x = \frac{-b \pm \sqrt{b^2 - 4ac}}{2a}
<<
```

![A sentence with formulas, and the quadratic formula under it](demo/images/use-math.png)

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

![A theorem with its proof, and a sentence that refers to it](demo/images/use-theorem.png)

### Code

Language-specific blocks of code can be added and executed. `Shift-Enter` runs it, and what it prints is kept in the note.

```
>> python
n = 12
print([d for d in range(1, n + 1) if n % d == 0])
<<
```

![Running a block of Python, changing a number in it and running it again](demo/images/use-code.gif)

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

![A commutative diagram](demo/images/use-drawing.png)

### Videos

`>> video` shows a video file. `Space` plays and pauses it.

```
The volume of a ball, one variable at a time:

>> video
sphere.mp4
<<
```

![A video of a small piece of a ball growing to fill it, beside the integral for its volume](demo/images/use-video.gif)

### Live preview

`:live` splits the window in two: the note as typed, and a preview that follows as it's edited. Moving in one
moves the other. The two are side by side in a wide window, and one above the other in a tall one.

![A note as typed, with its table of contents open, beside its live preview](demo/images/use-live.png)

## License

[MIT](LICENSE). notedown began as a fork of
[render-markdown.nvim](https://github.com/MeanderingProgrammer/render-markdown.nvim).
