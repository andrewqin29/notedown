-- Every color notedown uses. All of its highlight groups are defined here, twice over:
--
--   * from the colorscheme, for all of nvim. Most link to its groups and can be set in
--     it instead (they're defaults); the rest are worked out from it
--   * from a theme (themes/), if one is on, in a namespace of their own (NS) that only
--     notes' windows use (themes.lua)
--
-- Nothing else in notedown names a color: images are made in these groups' (M.get).
-- themes/README.md says what's in a theme.

local M = {}

M.NS = vim.api.nvim_create_namespace("notedown.theme")

-- Groups of one color: what each links to in the colorscheme, and its color from a
-- theme's t (M.fill), if it isn't a background.
local GROUPS = {
  -- headings: their color (heading images, the breadcrumb and contents), and
  -- the bar behind ### to ######
  NotedownH1 = { "@markup.heading.1.markdown", function(t) return t.headings[1] end },
  NotedownH2 = { "@markup.heading.2.markdown", function(t) return t.headings[2] end },
  NotedownH3 = { "@markup.heading.3.markdown", function(t) return t.headings[3] end },
  NotedownH4 = { "@markup.heading.4.markdown", function(t) return t.headings[4] end },
  NotedownH5 = { "@markup.heading.5.markdown", function(t) return t.headings[5] end },
  NotedownH6 = { "@markup.heading.6.markdown", function(t) return t.headings[6] end },
  NotedownH3Bg = { "DiffChange" },
  NotedownH4Bg = { "DiffDelete" },
  NotedownH5Bg = { "Visual" },
  NotedownH6Bg = { "CursorColumn" },
  -- `code`, and a >> code block's label
  NotedownCode = { "ColorColumn" },
  NotedownCodeLabel = { "@label", function(t) return t.link end },
  -- a >> output block's text, its label and the line before it; and how long code has run
  NotedownOutput = { "Comment", function(t) return t.dim end },
  NotedownOutputLabel = { "LineNr", function(t) return t.dim end },
  NotedownOutputBar = { "LineNr", function(t) return t.dim end },
  NotedownRunning = { "LineNr", function(t) return t.dim end },
  NotedownUnchecked = { "@markup.list.unchecked", function(t) return t.dim end },
  NotedownChecked = { "@markup.list.checked", function(t) return t.tip end },
  NotedownQuote = { "@markup.quote", function(t) return t.dim end },
  NotedownDash = { "LineNr", function(t) return t.dim end },
  -- a table's lines
  NotedownTableBorder = { "LineNr", function(t) return t.dim end },
  -- a footnote's number in the text
  NotedownFootnoteRef = { "@markup.link", function(t) return t.link end },
  -- a link to a note or heading that isn't there
  NotedownLinkMissing = { "Comment", function(t) return t.dim end },
  -- where an image in a line of text goes, when it's shown below the line
  NotedownImageAnchor = { "Special", function(t) return t.link end },
  -- why a formula, drawing, diagram, video or picture isn't shown
  NotedownError = { "DiagnosticError", function(t) return t.caution end },
  -- what you type, in the help popup
  NotedownHelpKey = { "@label", function(t) return t.link end },
}

-- The colorscheme's color for each callout; a theme has its own.
local CALLOUTS = { note = "DiagnosticInfo", tip = "DiagnosticOk", important = "DiagnosticHint",
  warning = "DiagnosticWarn", caution = "DiagnosticError" }

-- How much of a callout's color is mixed into the page's for its tint; and of a theorem
-- block's on a light page, for its first word's gray to stand out.
M.TINT, M.LIGHT_TINT = 0.12, 0.05

-- How much darker than its tint `code` in a callout is, on a light and a dark one.
M.CODE_SHADE = { light = 0.1, dark = 0.6 }

-- The background of a theorem's first word, in black on it, whatever the theme: a gray
-- softer than white.
local TAG = 0xd0d0d0

-- A >> title's color on a light page and a dark one, unless the colorscheme sets it.
local TITLE = { light = 0x5b21b6, dark = 0x9d5cff }

local WHITE, BLACK, YELLOW, DARK_YELLOW = 0xffffff, 0x000000, 0xffd700, 0x7a5c00

-- That much of one color in another.
function M.blend(fg, bg, amount)
  local function channel(shift)
    local a, b = bit.band(bit.rshift(fg, shift), 0xff), bit.band(bit.rshift(bg, shift), 0xff)
    return bit.lshift(math.floor(b + (a - b) * amount + 0.5), shift)
  end
  return bit.bor(channel(16), channel(8), channel(0))
end
local blend = M.blend

function M.is_light(color)
  return bit.rshift(color, 16) + bit.band(bit.rshift(color, 8), 0xff) + bit.band(color, 0xff) > 3 * 127
end
local is_light = M.is_light

-- White, or black on something light.
local function against(color) return is_light(color) and BLACK or WHITE end

local theme -- the one on, filled in, or nil

-- A group's colors in the colorscheme, its links followed: nvim would follow them through
-- the theme of the window you're in. One that isn't set is its general one's.
function M.colorscheme(name)
  for _ = 1, 20 do
    local found = vim.api.nvim_get_hl(0, { name = name, create = false })
    if found.link then
      name = found.link
    elseif next(found) or not name:find("^@.*%.") then
      return found
    else
      name = name:match("^(.*)%.")
    end
  end
  return {}
end
local colorscheme = M.colorscheme

-- A group's colors, as notes show it.
function M.get(name)
  local own = theme and vim.api.nvim_get_hl(M.NS, { name = name })
  return own and next(own) and own or colorscheme(name)
end

-- What's behind diagrams' text: the theme's page, else black or white.
function M.page()
  if theme then return theme.bg end
  return is_light(colorscheme("Normal").bg or BLACK) and WHITE or BLACK
end

-- The groups worked out from a few colors: bg, fg, title, strong, dim, highlight, code (the
-- text of `code`), and callout (what gives a kind's color).
local function shared(c, set)
  local light = is_light(c.bg)
  local theorem_tint = blend(c.strong, c.bg, light and M.LIGHT_TINT or M.TINT)

  -- Bullets and list numbers: the text's color, with no background of their
  -- own, so a callout's tint shows behind them.
  set("NotedownBullet", { fg = c.fg, default = true })

  -- Callouts (blocks.lua): the tint behind the block, and the bar and title
  -- in the callout's color on it, and the tint as a text color, for the strip
  -- under the block; and `code` in it, on a darker shade of the tint.
  for name, kind in pairs(require("notedown.blocks").kinds) do
    if kind.bg then
      local fg = kind.theorem and c.strong or c.callout(name)
      local tint = kind.theorem and theorem_tint or blend(fg, c.bg, M.TINT)
      set(kind.bg, { bg = tint })
      set(kind.fg, { fg = fg, bg = tint })
      set(kind.edge, { fg = tint })
      set(kind.shade, { fg = c.code, bg = blend(BLACK, tint, is_light(tint) and M.CODE_SHADE.light or M.CODE_SHADE.dark) })
    end
  end

  -- A >> title.
  set("NotedownTitle", { fg = c.title, bold = true, default = true })

  -- Theorem blocks: their text, and their title where it isn't an image.
  set("NotedownTheoremText", { fg = c.strong })
  set("NotedownTheoremTitle", { fg = c.strong, bg = theorem_tint, bold = true, underline = true })
  -- (reversed, as the tint would replace a background)
  set("NotedownTheoremTag", { fg = TAG, bg = BLACK, bold = true, reverse = true })

  -- ==highlights==; --strikethroughs--; picture captions, dim and italic.
  set("NotedownHighlight", { bg = c.highlight, fg = against(c.highlight) })
  -- In a callout the tint replaces any background, so there the yellow is a
  -- reversed text color, and the text is in the tint's color; on a light tint,
  -- a dark yellow, for the text to be readable.
  set("NotedownCalloutHighlight", { fg = light and DARK_YELLOW or c.highlight, reverse = true })
  set("NotedownStrikethrough", { strikethrough = true })
  -- Links to web pages and other notes, over their color.
  set("NotedownLinkUnderline", { underline = true })
  -- Footnotes at the end of a note: the text's color, halfway to the
  -- background.
  set("NotedownFootnote", { fg = blend(c.fg, c.bg, 0.5) })
  -- How many lines are folded, after a folded line; and nothing for the line itself.
  set("NotedownFold", { fg = c.dim })
  set("NotedownFolded", {})
  set("NotedownImageCaption", { fg = c.dim, italic = true })
  -- >> boxed: its text, and the border in the page's text color.
  set("NotedownBoxText", { fg = c.strong })
  set("NotedownBoxBorder", { fg = c.fg })
  -- A table's first row.
  set("NotedownTableHead", { bold = true, default = true })
  -- Typeset math, drawings and diagrams are in this color.
  set("NotedownMath", { fg = c.strong })

  -- Emphasis is bold, italic and underlined whatever the colorscheme does elsewhere.
  set("@markup.strong.notedown_inline", { bold = true })
  set("@markup.italic.notedown_inline", { italic = true })
  set("@markup.underline.notedown_inline", { underline = true })
end

-- What markdown's parser finds in notes: { language, capture } each.
local function captures()
  local list = {}
  for lang, markdown in pairs({ notedown = "markdown", notedown_inline = "markdown_inline" }) do
    local ok, query = pcall(vim.treesitter.query.get, lang, "highlights")
    for _, capture in ipairs(ok and query and query.captures or {}) do list[#list + 1] = { lang, markdown, capture } end
  end
  return list
end

-- From the colorscheme.
local function from_colorscheme()
  local function set(name, opts) vim.api.nvim_set_hl(0, name, opts) end
  for name, group in pairs(GROUPS) do set(name, { link = group[1], default = true }) end
  -- In the colors a colorscheme gives it in markdown: the note's language is a copy
  -- of markdown (queries.lua). But `code` on the code background.
  for _, found in ipairs(captures()) do
    set("@" .. found[3] .. "." .. found[1], { link = "@" .. found[3] .. "." .. found[2], default = true })
  end
  set("@markup.raw.notedown_inline", { link = "NotedownCode" })
  local normal = colorscheme("Normal")
  local bg = normal.bg or BLACK
  local plain = against(bg)
  shared({
    bg = bg,
    fg = normal.fg or plain,
    title = is_light(bg) and TITLE.light or TITLE.dark,
    strong = plain,
    dim = colorscheme("Comment").fg,
    highlight = YELLOW,
    code = colorscheme("NotedownCode").fg or normal.fg,
    callout = function(name) return colorscheme(CALLOUTS[name]).fg or plain end,
  }, set)
end

-- Themes ------------------------------------------------------------------

-- Code in >> blocks: the color of what a parser or a syntax file finds, by the start
-- of its name, from a theme's syntax colors.
local SYNTAX = {
  keyword = { "@keyword", "@conditional", "@repeat", "@include", "@exception", "@tag", "Statement", "Keyword",
    "Conditional", "Repeat", "Exception", "PreProc", "Include", "Define", "Macro", "Label" },
  string = { "@string", "@character", "String", "Character" },
  number = { "@number", "@boolean", "@constant", "@float", "Number", "Float", "Boolean", "Constant" },
  func = { "@function", "@method", "@constructor", "Function" },
  type = { "@type", "@module", "@namespace", "@attribute", "@label", "Type", "StorageClass", "Structure", "Typedef",
    "Special", "SpecialChar", "Tag" },
  comment = { "@comment", "Comment", "SpecialComment" },
  text = { "@variable", "@property", "@field", "@parameter", "@operator", "@punctuation", "Identifier", "Operator",
    "Delimiter" },
}

local function number(color) return tonumber(color:sub(2), 16) end

-- A theme (a file of themes/, checked by themes.lua) with all its colors there, as
-- numbers: what it leaves out follows from the others.
function M.fill(given)
  local t = { headings = {}, syntax = {} }
  for name, value in pairs(given) do
    if type(value) == "string" and value:find("^#") then t[name] = number(value) end
  end
  t.gray = given.gray == true
  t.strong = t.strong or t.fg
  t.dim = t.dim or blend(t.fg, t.bg, 0.5)
  t.link = t.link or t.fg
  for i = 1, 6 do
    local color = given.headings and given.headings[i]
    t.headings[i] = color and number(color) or t.headings[i - 1] or t.link
  end
  t.title = t.title or t.headings[1]
  for _, name in ipairs({ "note", "tip", "important", "warning", "caution" }) do t[name] = t[name] or t.link end
  t.highlight = t.highlight or YELLOW
  t.code = t.code or blend(t.fg, t.bg, 0.1)
  t.selection = t.selection or blend(t.fg, t.bg, 0.2)
  local syntax = { keyword = t.important, string = t.tip, number = t.warning, func = t.note, type = t.link,
    comment = t.dim, text = t.fg }
  for name, color in pairs(syntax) do
    local own = given.syntax and given.syntax[name]
    t.syntax[name] = own and number(own) or color
  end
  return t
end

-- The color of what markdown's parser finds.
local function markup(t, capture)
  local level = capture:match("^markup%.heading%.(%d)")
  if level then return t.headings[tonumber(level)] end
  if capture:find("^markup%.link") then return t.link end
  if capture:find("^punctuation") or capture:find("^string%.escape") then return t.dim end
  if capture:find("^markup") then return t.fg end
end

local function from_theme(t)
  local function set(name, opts)
    opts.default = nil
    vim.api.nvim_set_hl(M.NS, name, opts)
  end
  -- The cursor on a light page (themes.lua), which nvim has one of for all windows.
  vim.api.nvim_set_hl(0, "NotedownCursor", { fg = t.bg, bg = t.fg })
  -- The window itself.
  local page, quiet = { fg = t.fg, bg = t.bg }, { fg = t.dim, bg = t.bg }
  for name, colors in pairs({
    Normal = page, NormalNC = page, NormalFloat = page, SignColumn = quiet, FoldColumn = quiet, LineNr = quiet,
    LineNrAbove = quiet, LineNrBelow = quiet, EndOfBuffer = quiet, WinBar = quiet, WinBarNC = quiet, FloatBorder = quiet,
    FloatFooter = quiet, FloatTitle = { fg = t.link, bg = t.bg, bold = true }, WinSeparator = { fg = t.dim, bg = t.bg },
    CursorLineNr = { fg = t.fg, bg = t.bg }, CursorLine = { bg = blend(t.fg, t.bg, 0.08) }, ColorColumn = { bg = t.code },
    Visual = { bg = t.selection }, NonText = { fg = t.dim }, Folded = {},
    MatchParen = { bg = t.selection, bold = true }, Search = { fg = against(t.highlight), bg = t.highlight },
    CurSearch = { fg = t.bg, bg = t.caution }, IncSearch = { fg = t.bg, bg = t.caution },
  }) do
    set(name, vim.deepcopy(colors))
  end

  -- Code. (A group for one language is its general one's, unless the colorscheme set it.)
  local known = vim.api.nvim_get_hl(0, {})
  for kind, names in pairs(SYNTAX) do
    for _, name in ipairs(names) do
      set(name, { fg = t.syntax[kind] })
      if name:sub(1, 1) == "@" then
        for other in pairs(known) do
          if vim.startswith(other, name .. ".") and not other:find("notedown") then set(other, { fg = t.syntax[kind] }) end
        end
      end
    end
  end

  for _, found in ipairs(captures()) do
    local color = markup(t, found[3])
    if color then set("@" .. found[3] .. "." .. found[1], { fg = color }) end
  end
  for name, group in pairs(GROUPS) do
    if group[2] then set(name, { fg = group[2](t) }) end
  end
  for level = 3, 6 do set("NotedownH" .. level .. "Bg", { bg = blend(t.headings[level], t.bg, 0.2) }) end
  set("NotedownCode", { fg = t.fg, bg = t.code })
  set("@markup.raw.notedown_inline", { fg = t.fg, bg = t.code })
  shared({ bg = t.bg, fg = t.fg, title = t.title, strong = t.strong, dim = t.dim, highlight = t.highlight, code = t.fg,
    callout = function(name) return t[name] end }, set)
end

-- Define them all: again when the colorscheme changes.
function M.define()
  from_colorscheme()
  if theme then from_theme(theme) end
end

-- Turn a theme on, or with nil off.
function M.use(given)
  theme = given and M.fill(given)
  if theme then from_theme(theme) end
end

-- What fn gives with that theme on (nil for none), only while it runs: nothing is drawn.
function M.with(given, fn)
  local before = theme
  theme = given and M.fill(given)
  if theme then from_theme(theme) end
  local ok, result = xpcall(fn, debug.traceback)
  theme = before
  if theme then from_theme(theme) end
  if not ok then error(result, 0) end
  return result
end

function M.setup()
  M.define()
  vim.api.nvim_create_autocmd("ColorScheme", {
    group = vim.api.nvim_create_augroup("notedown.highlights", { clear = true }),
    callback = M.define,
  })
end

return M
