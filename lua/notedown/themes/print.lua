-- For printing without color: black and gray on white, with no large dark areas. The
-- default for :export (export.lua).
return {
  name = "Print",
  bg = "#ffffff",
  fg = "#000000",
  strong = "#000000",
  dim = "#6a6a6a",
  title = "#000000",
  headings = { "#000000", "#000000", "#000000", "#222222", "#333333", "#444444" },
  link = "#000000",
  note = "#5a5a5a",
  tip = "#5a5a5a",
  important = "#3a3a3a",
  warning = "#3a3a3a",
  caution = "#111111",
  highlight = "#d6d6d6",
  code = "#eeeeee",
  added = "#ececec",
  removed = "#d0d0d0",
  syntax = { keyword = "#000000", string = "#5c5c5c", number = "#3a3a3a", func = "#000000", type = "#3a3a3a",
    comment = "#7a7a7a", text = "#1e1e1e" },
  gray = true,
}
