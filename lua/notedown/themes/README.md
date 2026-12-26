# Making a theme

A theme is one file of colors. Put yours in `lua/notedown/themes/` in your Neovim config
(`~/.config/nvim`), and `:theme` lists it. The file's name is what `:theme name` takes.

```lua
-- ~/.config/nvim/lua/notedown/themes/forest.lua
return {
  name = "Forest",
  bg = "#101a14",
  fg = "#d5e0d0",
  headings = { "#9fd08a", "#e0c080" },
  link = "#80c8b0",
}
```

Open `:theme` again after saving the file to see the change: it's read each time.

Only `bg` and `fg` are needed. Every color is written `"#rrggbb"`, and what you leave out
follows from the others:

| Color | What it's for | Without it |
|--|--|--|
| `bg` `fg` | the page, and its text | (needed) |
| `title` | `>> title` and `>> subtitle` blocks | the first of `headings` |
| `strong` | math, drawings, diagrams, theorem blocks, `>> boxed` | `fg` |
| `dim` | line numbers, table lines, captions, quotes | halfway from `fg` to `bg` |
| `link` | links and references, footnote numbers | `fg` |
| `headings` | a list, from `#` to `######` | the one before, or `link` |
| `note` `tip` `important` `warning` `caution` | callouts; their tints follow | `link` |
| `highlight` | `==highlight==` and search matches | yellow |
| `code` | the background of `code` | a little of `fg` in `bg` |
| `selection` | the background of selected text | a little more |
| `added` `removed` | the backgrounds of lines in a `>> diff` block | a little green or red in `bg` |
| `syntax` | code in `>>` blocks: a table with any of `keyword` `string` `number` `func` `type` `comment` `text` | `important` `tip` `warning` `note` `link` `dim` `fg` |

One more, `gray = true`, makes pictures and drawings gray when it's what a note is exported
in (`:export`).

A theorem's first word is black on light gray in every theme.

To share one, add its file here, and its name to `ORDER` in `../themes.lua`. What each
color is used for is all in `../highlights.lua`.
