-- notedown's highlight groups. Most link to the colorscheme's groups and can
-- be set in it instead (they're defaults); the rest are worked out from it.
-- All are set again when the colorscheme changes.

local M = {}

local LINKS = {
  -- headings: their color (heading images, the breadcrumb and contents), and
  -- the bar behind ### to ######
  NotedownH1 = "@markup.heading.1.markdown",
  NotedownH2 = "@markup.heading.2.markdown",
  NotedownH3 = "@markup.heading.3.markdown",
  NotedownH4 = "@markup.heading.4.markdown",
  NotedownH5 = "@markup.heading.5.markdown",
  NotedownH6 = "@markup.heading.6.markdown",
  NotedownH3Bg = "DiffChange",
  NotedownH4Bg = "DiffDelete",
  NotedownH5Bg = "Visual",
  NotedownH6Bg = "CursorColumn",
  -- `code`, and a >> code block's label
  NotedownCode = "ColorColumn",
  NotedownCodeLabel = "@label",
  NotedownUnchecked = "@markup.list.unchecked",
  NotedownChecked = "@markup.list.checked",
  NotedownQuote = "@markup.quote",
  NotedownDash = "LineNr",
  -- a table's lines
  NotedownTableBorder = "LineNr",
  -- a footnote's number in the text
  NotedownFootnoteRef = "@markup.link",
  -- a link to a note or heading that isn't there
  NotedownLinkMissing = "Comment",
  -- where an image in a line of text goes, when it's shown below the line
  NotedownImageAnchor = "Special",
  -- why a formula, drawing, diagram, video or picture isn't shown
  NotedownError = "DiagnosticError",
  -- what you type, in the help popup
  NotedownHelpKey = "@label",
}

-- How much of a callout's color is mixed into the editor's background for
-- its tint.
M.TINT = 0.12

-- How much darker than its tint `code` in a callout is, on a light and a dark one.
M.CODE_SHADE = { light = 0.1, dark = 0.6 }

-- How much of a theorem's text color is mixed into its tint for the background of
-- its first word: a gray, softer than the text.
M.TAG_SHADE = 0.79

local function blend(fg, bg, amount)
  local function channel(shift)
    local a, b = bit.band(bit.rshift(fg, shift), 0xff), bit.band(bit.rshift(bg, shift), 0xff)
    return bit.lshift(math.floor(b + (a - b) * amount + 0.5), shift)
  end
  return bit.bor(channel(16), channel(8), channel(0))
end

local function is_light(color)
  return bit.rshift(color, 16) + bit.band(bit.rshift(color, 8), 0xff) + bit.band(color, 0xff) > 3 * 127
end

local function get(name)
  return vim.api.nvim_get_hl(0, { name = name, link = false })
end

function M.define()
  for name, link in pairs(LINKS) do
    vim.api.nvim_set_hl(0, name, { link = link, default = true })
  end

  -- Bullets and list numbers: the text's color, with no background of their
  -- own, so a callout's tint shows behind them.
  local normal = get("Normal")
  vim.api.nvim_set_hl(0, "NotedownBullet", { fg = normal.fg, default = true })

  -- Callouts (blocks.lua): the tint behind the block, and the bar and title
  -- in the callout's color on it, and the tint as a text color, for the strip
  -- under the block; and `code` in it, on a darker shade of the tint.
  for _, kind in pairs(require("notedown.blocks").kinds) do
    if kind.bg then
      local plain = is_light(normal.bg or 0) and 0 or 0xffffff
      local fg = kind.color and get(kind.color).fg or plain
      local tint = blend(fg, normal.bg or 0, M.TINT)
      vim.api.nvim_set_hl(0, kind.bg, { bg = tint })
      vim.api.nvim_set_hl(0, kind.fg, { fg = fg, bg = tint })
      vim.api.nvim_set_hl(0, kind.edge, { fg = tint })
      vim.api.nvim_set_hl(0, kind.shade, { fg = get("NotedownCode").fg or normal.fg,
        bg = blend(0, tint, is_light(tint) and M.CODE_SHADE.light or M.CODE_SHADE.dark) })
    end
  end

  -- Theorem blocks: their text, and their title where it isn't an image.
  local theorem = get("NotedownTheorem")
  vim.api.nvim_set_hl(0, "NotedownTheoremText", { fg = theorem.fg })
  vim.api.nvim_set_hl(0, "NotedownTheoremTitle", { fg = theorem.fg, bg = theorem.bg, bold = true, underline = true })

  -- (reversed, as the tint would replace a background; and on the tint, which shows
  -- around the image that goes over it)
  vim.api.nvim_set_hl(0, "NotedownTheoremTag", { fg = blend(theorem.fg, theorem.bg, M.TAG_SHADE), bg = theorem.bg, bold = true, reverse = true })

  -- ==highlights==, bright yellow; --strikethroughs--; picture captions, dim and italic.
  vim.api.nvim_set_hl(0, "NotedownHighlight", { bg = "#ffd700", fg = "#000000" })
  -- In a callout the tint replaces any background, so there the yellow is a
  -- reversed text color, and the text is in the tint's color; on a light tint,
  -- a dark yellow, for the text to be readable.
  vim.api.nvim_set_hl(0, "NotedownCalloutHighlight", { fg = is_light(normal.bg or 0) and "#7a5c00" or "#ffd700", reverse = true })
  vim.api.nvim_set_hl(0, "NotedownStrikethrough", { strikethrough = true })
  -- Footnotes at the end of a note: the text's color, halfway to the
  -- background.
  vim.api.nvim_set_hl(0, "NotedownFootnote", { fg = blend(normal.fg or 0xffffff, normal.bg or 0, 0.5) })
  vim.api.nvim_set_hl(0, "NotedownImageCaption", { fg = get("Comment").fg, italic = true })
  -- >> boxed: white text, the border in the editor's text color.
  vim.api.nvim_set_hl(0, "NotedownBoxText", { fg = "#ffffff" })
  vim.api.nvim_set_hl(0, "NotedownBoxBorder", { fg = normal.fg })
  -- A table's first row.
  vim.api.nvim_set_hl(0, "NotedownTableHead", { bold = true, default = true })
  -- Typeset math, and drawings, are in this color.
  vim.api.nvim_set_hl(0, "NotedownMath", { fg = is_light(normal.bg or 0) and "#000000" or "#ffffff" })

  -- What markdown's parser finds, in the colors a colorscheme gives it in
  -- markdown: the note's language is a copy of markdown (queries.lua).
  for lang, markdown in pairs({ notedown = "markdown", notedown_inline = "markdown_inline" }) do
    local ok, query = pcall(vim.treesitter.query.get, lang, "highlights")
    for _, capture in ipairs(ok and query and query.captures or {}) do
      vim.api.nvim_set_hl(0, "@" .. capture .. "." .. lang, { link = "@" .. capture .. "." .. markdown, default = true })
    end
  end
  -- But `code` on the code background, and emphasis bold, italic and underlined
  -- whatever the colorscheme does elsewhere.
  vim.api.nvim_set_hl(0, "@markup.raw.notedown_inline", { link = "NotedownCode" })
  vim.api.nvim_set_hl(0, "@markup.strong.notedown_inline", { bold = true })
  vim.api.nvim_set_hl(0, "@markup.italic.notedown_inline", { italic = true })
  vim.api.nvim_set_hl(0, "@markup.underline.notedown_inline", { underline = true })
end

function M.setup()
  M.define()
  vim.api.nvim_create_autocmd("ColorScheme", {
    group = vim.api.nvim_create_augroup("notedown.highlights", { clear = true }),
    callback = M.define,
  })
end

return M
