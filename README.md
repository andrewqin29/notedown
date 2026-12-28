<p align="center">
  <img src="https://raw.githubusercontent.com/andrewqin29/notedown/media/demo/readme/hero.png" alt="notedown: Notes with math, videos and code execution, rendered in Neovim. Below the title, a note on memory with a definition, a circuit and a theorem, in a navy color scheme" width="100%">
</p>

<p align="center">
  <a href="https://neovim.io"><img alt="Neovim 0.11+" src="https://img.shields.io/badge/neovim-0.11%2B-a7cecd?style=flat-square&labelColor=0f1b2d"></a>
  <a href="https://github.com/andrewqin29/notedown/blob/main/doc/guide.md"><img alt="Guide" src="https://img.shields.io/badge/docs-guide-d0bc6a?style=flat-square&labelColor=0f1b2d"></a>
  <a href="https://github.com/andrewqin29/notedown/blob/main/LICENSE"><img alt="MIT license" src="https://img.shields.io/badge/license-MIT-f8aa05?style=flat-square&labelColor=0f1b2d"></a>
</p>

## Install

With [lazy.nvim](https://github.com/folke/lazy.nvim):

```lua
{
  "andrewqin29/notedown",
  lazy = false,
}
```

Needs Neovim 0.11 or later, on Linux or macOS. Images are drawn with the kitty graphics protocol, so formulas and pictures need [Ghostty](https://ghostty.org) or [kitty](https://sw.kovidgoyal.net/kitty/); in tmux, also `set -g allow-passthrough on`. Everything else is optional, and `:checkhealth notedown` shows what's missing.

<details>
<summary>Optional programs</summary>

| For | Install |
| --- | --- |
| any image: formulas, headings, ... | [Ghostty](https://ghostty.org) or [kitty](https://sw.kovidgoyal.net/kitty/), ImageMagick 7, and `termguicolors` on |
| headings | fontconfig; the terminal's font, if it's installed on the system |
| formulas and TikZ drawings | `pdflatex` and Ghostscript; `tikz` and `tikz-cd` for drawings |
| mermaid diagrams | [mermaid-cli](https://github.com/mermaid-js/mermaid-cli) and Google Chrome |
| videos | `ffmpeg` |
| saving a PDF | Google Chrome or Chromium, and poppler |
| running code | the language's own program, such as `python3` |
| colors in code | [nvim-treesitter](https://github.com/nvim-treesitter/nvim-treesitter), with the language's parser |
| icons for languages | [nvim-web-devicons](https://github.com/nvim-tree/nvim-web-devicons) |
| completion of tags | [blink.cmp](https://github.com/saghen/blink.cmp) or [nvim-cmp](https://github.com/hrsh7th/nvim-cmp); `Ctrl-x Ctrl-o` works without |

</details>

## Use

| Write | To get |
| --- | --- |
| `$...$`, `>> latex` | formulas in a line, or on their own |
| `>> theorem`, `>> proof`, `@name` | numbered theorems, and references to them |
| `>> python`, `>> ocaml`, ... | code that runs in the note |
| `>> tikz`, `>> mermaid` | drawings |
| `>> video` | a video, played with `Space` |
| `>> note`, `>> warning`, ... | callouts |

The [guide](doc/guide.md) has the rest, and [example.nd](doc/example.nd) is a longer note to try things in.

<p align="center">
  <img src="https://raw.githubusercontent.com/andrewqin29/notedown/media/demo/readme/grid.webp" alt="Four panels in a navy color scheme: a formula, a numbered theorem with its proof, a block of Python run in the note, and a video of a ball's volume" width="100%">
</p>

<p align="center">
  <img src="https://raw.githubusercontent.com/andrewqin29/notedown/media/demo/readme/live.webp" alt="notedown live mode: editing the raw note on the right while the rendered preview on the left updates in real time, in a navy color scheme" width="100%">
</p>

## License

[MIT](LICENSE). notedown began as a fork of [render-markdown.nvim](https://github.com/MeanderingProgrammer/render-markdown.nvim).
