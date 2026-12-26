-- Defines every color notedown uses, as highlight groups. They exist twice:
--
--   from the colorscheme  for all of Neovim. Most are links that a colorscheme can
--                         override.
--   from a theme          only if one is on, in a namespace (NS) used by notes' windows
--                         (themes.lua). See themes/README.md.
--
-- The setting `colors` changes some of a theme's colors. Without a theme, the groups that those
-- change are in a namespace too.
--
-- No other file names a color. Images use these groups too, through M.get.

local M = {}

M.NS = vim.api.nvim_create_namespace("notedown.theme")

-- Groups with a single color. Each has the colorscheme group it links to, and a
-- function that picks its color from a filled-in theme (M.fill). Those without one are
-- backgrounds.
local GROUPS = {
  -- Heading colors, and the bar behind ### to ######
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
  -- `code`, and the label above a >> code block
  NotedownCode = { "ColorColumn" },
  NotedownCodeLabel = { "@label", function(t) return t.link end },
  -- A block's output, its label and the line beside it, and how long code has been
  -- running
  NotedownOutput = { "Comment", function(t) return t.dim end },
  NotedownOutputLabel = { "LineNr", function(t) return t.dim end },
  NotedownOutputBar = { "LineNr", function(t) return t.dim end },
  NotedownRunning = { "LineNr", function(t) return t.dim end },
  NotedownUnchecked = { "@markup.list.unchecked", function(t) return t.dim end },
  NotedownChecked = { "@markup.list.checked", function(t) return t.tip end },
  NotedownQuote = { "@markup.quote", function(t) return t.dim end },
  NotedownDash = { "LineNr", function(t) return t.dim end },
  -- A table's borders
  NotedownTableBorder = { "LineNr", function(t) return t.dim end },
  -- The number of a formula
  NotedownNumber = { "Comment", function(t) return t.dim end },
  -- A footnote's number in the text
  NotedownFootnoteRef = { "@markup.link", function(t) return t.link end },
  -- A link to a missing file or heading
  NotedownLinkMissing = { "Comment", function(t) return t.dim end },
  -- Marks the place of an image that is shown below the line
  NotedownImageAnchor = { "Special", function(t) return t.link end },
  -- The reason why something can't be drawn
  NotedownError = { "DiagnosticError", function(t) return t.caution end },
  -- What to type, in the help popup
  NotedownHelpKey = { "@label", function(t) return t.link end },
}

-- Callout colors from the colorscheme. Themes have their own.
local CALLOUTS = { note = "DiagnosticInfo", tip = "DiagnosticOk", important = "DiagnosticHint",
  warning = "DiagnosticWarn", caution = "DiagnosticError" }

-- How much of a callout's color is mixed into its background. Theorems on a light page
-- use less, so that the gray behind their first word stands out.
M.TINT, M.LIGHT_TINT = 0.12, 0.05

-- How much darker `code` in a callout is than the callout's background, for a light and
-- a dark one.
M.CODE_SHADE = { light = 0.1, dark = 0.6 }

-- The gray behind a theorem's first word, in every theme.
local TAG = 0xd0d0d0

-- The default color of a >> title, on a light and a dark page.
local TITLE = { light = 0x5b21b6, dark = 0x9d5cff }

-- What a diff's added and removed lines are tinted with, in themes that don't say.
local GREEN, RED = 0x2da44e, 0xe5484d

local WHITE, BLACK, YELLOW, DARK_YELLOW = 0xffffff, 0x000000, 0xffd700, 0x7a5c00

-- Mixes `amount` (0 to 1) of fg into bg.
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

-- The readable text color on a background: black or white.
local function against(color) return is_light(color) and BLACK or WHITE end

-- The theme that's on, as given, or nil. And the colors in the namespace, filled in, or nil if it
-- isn't used.
local theme, colors

-- A group's colors in the colorscheme. We follow links ourselves, because Neovim would
-- follow them through the current window's theme. If @a.b.c isn't set, falls back to
-- @a.b.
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

-- A group's colors as shown in notes.
function M.get(name)
  local own = colors and vim.api.nvim_get_hl(M.NS, { name = name })
  return own and next(own) and own or colorscheme(name)
end

-- A group's text color as LaTeX and ImageMagick take it, without a #.
function M.hex(name) return ("%06X"):format(M.get(name).fg or 0xffffff) end

-- The background to draw diagrams on: the theme's, or else black or white.
function M.page()
  if theme or colors and require("notedown.config").get("colors").bg then return colors.bg end
  return is_light(colorscheme("Normal").bg or BLACK) and WHITE or BLACK
end

-- Sets the groups that are derived from a few colors `c`: bg, fg, title, strong, dim,
-- highlight, code (the text of `code`) and callout (a function of its name).
local function shared(c, set)
  local light = is_light(c.bg)
  local theorem_tint = blend(c.strong, c.bg, light and M.LIGHT_TINT or M.TINT)

  -- Bullets and numbers. No background, so that a callout's shows through.
  set("NotedownBullet", { fg = c.fg, default = true })

  -- Callouts: the background (bg), the bar and title (fg), the strip below the block
  -- (edge), and `code` (shade).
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

  -- Theorems: their text, and their title when it isn't drawn as an image.
  set("NotedownTheoremText", { fg = c.strong })
  set("NotedownTheoremTitle", { fg = c.strong, bg = theorem_tint, bold = true, underline = true })
  -- Reversed, because the callout's background would cover a normal one.
  set("NotedownTheoremTag", { fg = TAG, bg = BLACK, bold = true, reverse = true })

  -- Text styles.
  set("NotedownHighlight", { bg = c.highlight, fg = against(c.highlight) })
  -- Reversed for the same reason. On a light callout, a darker yellow keeps the text
  -- readable.
  set("NotedownCalloutHighlight", { fg = light and DARK_YELLOW or c.highlight, reverse = true })
  set("NotedownStrikethrough", { strikethrough = true })
  -- Links to web pages and notes, on top of their color.
  set("NotedownLinkUnderline", { underline = true })
  -- Footnotes at the end of the note, halfway between the text and the background.
  set("NotedownFootnote", { fg = blend(c.fg, c.bg, 0.5) })
  -- The number of folded lines. The folded line itself gets no color of its own.
  set("NotedownFold", { fg = c.dim })
  set("NotedownFolded", {})
  set("NotedownImageCaption", { fg = c.dim, italic = true })
  -- The text and border of >> boxed.
  set("NotedownBoxText", { fg = c.strong })
  set("NotedownBoxBorder", { fg = c.fg })
  -- A table's first row.
  set("NotedownTableHead", { bold = true, default = true })
  -- Math, drawings and diagrams.
  set("NotedownMath", { fg = c.strong })

  -- Always bold, italic and underlined, whatever the colorscheme does.
  set("@markup.strong.notedown_inline", { bold = true })
  set("@markup.italic.notedown_inline", { italic = true })
  set("@markup.underline.notedown_inline", { underline = true })
end

-- Everything markdown's queries can highlight in notes: { our language, markdown's,
-- capture }.
local function captures()
  local list = {}
  for lang, markdown in pairs({ notedown = "markdown", notedown_inline = "markdown_inline" }) do
    local ok, query = pcall(vim.treesitter.query.get, lang, "highlights")
    for _, capture in ipairs(ok and query and query.captures or {}) do list[#list + 1] = { lang, markdown, capture } end
  end
  return list
end

-- Defines the groups from the colorscheme.
local function from_colorscheme()
  local function set(name, opts) vim.api.nvim_set_hl(0, name, opts) end
  for name, group in pairs(GROUPS) do set(name, { link = group[1], default = true }) end
  -- Give notes the colors that the colorscheme uses for markdown, except for `code`.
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

-- For code in >> blocks: which theme color to use for each group, matched by the start
-- of its name.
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

local function number(color) return type(color) == "number" and color or tonumber(color:sub(2), 16) end

-- Converts a theme's colors to numbers, and works out the ones it leaves out.
function M.fill(given)
  local t = { headings = {}, syntax = {} }
  for name, value in pairs(given) do
    if type(value) == "number" or type(value) == "string" and value:find("^#") then t[name] = number(value) end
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
  t.added = t.added or blend(GREEN, t.bg, 0.25)
  t.removed = t.removed or blend(RED, t.bg, 0.25)
  local syntax = { keyword = t.important, string = t.tip, number = t.warning, func = t.note, type = t.link,
    comment = t.dim, text = t.fg }
  for name, color in pairs(syntax) do
    local own = given.syntax and given.syntax[name]
    t.syntax[name] = own and number(own) or color
  end
  return t
end

-- The theme's color for a markdown capture.
local function markup(t, capture)
  local level = capture:match("^markup%.heading%.(%d)")
  if level then return t.headings[tonumber(level)] end
  if capture:find("^markup%.link") then return t.link end
  if capture:find("^punctuation") or capture:find("^string%.escape") then return t.dim end
  if capture:find("^markup") then return t.fg end
end

-- The groups of a theme, by name.
local function groups_of(t)
  local groups = {}
  local function set(name, opts)
    opts.default = nil
    groups[name] = opts
  end
  -- The window itself.
  local page, quiet = { fg = t.fg, bg = t.bg }, { fg = t.dim, bg = t.bg }
  for name, opts in pairs({
    Normal = page, NormalNC = page, NormalFloat = page, SignColumn = quiet, FoldColumn = quiet, LineNr = quiet,
    LineNrAbove = quiet, LineNrBelow = quiet, EndOfBuffer = quiet, WinBar = quiet, WinBarNC = quiet, FloatBorder = quiet,
    FloatFooter = quiet, FloatTitle = { fg = t.link, bg = t.bg, bold = true }, WinSeparator = { fg = t.dim, bg = t.bg },
    CursorLineNr = { fg = t.fg, bg = t.bg }, CursorLine = { bg = blend(t.fg, t.bg, 0.08) }, ColorColumn = { bg = t.code },
    Visual = { bg = t.selection }, NonText = { fg = t.dim }, Folded = {},
    MatchParen = { bg = t.selection, bold = true }, Search = { fg = against(t.highlight), bg = t.highlight },
    CurSearch = { fg = t.bg, bg = t.caution }, IncSearch = { fg = t.bg, bg = t.caution },
  }) do
    set(name, vim.deepcopy(opts))
  end

  -- Diffs. The colorscheme's are made for its own background, not the theme's.
  for _, diff in ipairs({
    { t.added, "@diff.plus", "diffAdded", "DiffAdd" },
    { t.removed, "@diff.minus", "diffRemoved", "DiffDelete" },
    { t.selection, "@diff.delta", "diffChanged", "DiffChange" },
  }) do
    for i = 2, #diff do set(diff[i], { fg = t.fg, bg = diff[1] }) end
  end
  set("DiffText", { fg = t.fg, bg = blend(t.fg, t.bg, 0.3) })

  -- Code. Some colorschemes also set groups for a single language, so override those
  -- too.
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
  return groups
end

-- The colorscheme's colors, as a theme.
local function own_theme()
  local function of(group, what) return colorscheme(group)[what or "fg"] end
  local bg = of("Normal", "bg") or BLACK
  local t = { bg = bg, fg = of("Normal") or against(bg), title = is_light(bg) and TITLE.light or TITLE.dark,
    strong = against(bg), dim = of("Comment"), link = of("@markup.link.label.notedown_inline"), code = of("NotedownCode", "bg"),
    selection = of("Visual", "bg"), headings = {}, syntax = {} }
  for level = 1, 6 do t.headings[level] = of("NotedownH" .. level) end
  for name, group in pairs(CALLOUTS) do t[name] = of(group) end
  for kind, names in pairs(SYNTAX) do t.syntax[kind] = of(names[1]) end
  return t
end

-- A theme with the colors of the setting.
local function changed(given)
  local t = vim.deepcopy(given)
  for name, value in pairs(require("notedown.config").get("colors")) do
    if type(value) == "table" then
      t[name] = t[name] or {}
      for key, color in pairs(value) do t[name][key] = color end
    else
      t[name] = value
    end
  end
  return t
end

-- The cursor on light pages (themes.lua). Not in the namespace, as it's shared by all windows.
local function set_cursor() vim.api.nvim_set_hl(0, "NotedownCursor", { fg = colors.bg, bg = colors.fg }) end

local function put(groups)
  for name, opts in pairs(groups) do vim.api.nvim_set_hl(M.NS, name, opts) end
  set_cursor()
end

local THEME_NS, count = M.NS, 0

-- Fills the namespace for the theme and the setting.
local function fill_namespace()
  if theme then
    M.NS, colors = THEME_NS, M.fill(changed(theme))
    return put(groups_of(colors))
  end
  colors = nil
  if not next(require("notedown.config").get("colors")) then return end
  -- Only what differs because of the setting. The namespace is a new one, since a group can't
  -- be taken out of one.
  count = count + 1
  M.NS = vim.api.nvim_create_namespace("notedown.colors." .. count)
  local own = own_theme()
  colors = M.fill(changed(own))
  local before, groups = groups_of(M.fill(own)), {}
  for name, opts in pairs(groups_of(colors)) do
    for key, value in pairs(opts) do
      if value ~= before[name][key] then
        groups[name] = groups[name] or colorscheme(name)
        groups[name][key], groups[name].default = value, nil
      end
    end
  end
  put(groups)
end

-- Defines all groups. Runs again when the colorscheme changes.
function M.define()
  from_colorscheme()
  fill_namespace()
end

-- Turns a theme on, or off with nil.
function M.use(given)
  theme = given
  fill_namespace()
end

-- Whether notes have other colors than the colorscheme's, in NS.
function M.differs() return colors ~= nil end

-- Runs fn as if a theme were on and returns its result. It's the theme as it is, without the
-- setting's colors, which may not suit a printed page. Nothing is redrawn.
function M.with(given, fn)
  local before = { theme, colors, M.NS }
  theme, colors, M.NS = given, M.fill(given), THEME_NS
  put(groups_of(colors))
  local ok, result = xpcall(fn, debug.traceback)
  theme, colors, M.NS = before[1], before[2], before[3]
  if theme then put(groups_of(colors)) elseif colors then set_cursor() end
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
