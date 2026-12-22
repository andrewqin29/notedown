-- Typographic punctuation in rendered notes, drawn over what was typed,
-- which stays plain in the file:
--
--   --            ——   a dash
--   "x" 'x' it's  “x” ‘x’ it’s
--   1/2 3/4       ¹⁄₂ ³⁄₄  (only common ones: not 24/7 or 9/11)
--   (c) 2026      ©    (only before a year, so lists of (a), (b), (c) stay)
--   Acme(r)       ®    (only right after a name, so f(r) and log(r) stay)
--   (tm)          ™
--   ⟸ ⟹ ⟺ ⟼      ⇐ ⇒ ⇔ ↦  (the long arrows, as typed or pasted: few
--                       monospace fonts have them, and the terminal's
--                       fallback draws them two columns wide in the one
--                       column they're given, over the next character)
--
-- Everything is drawn in exactly the columns the typed text takes: hiding
-- characters would leave nvim wrapping the line as if they were still there,
-- putting justified lines out of line. So the dash is two em dashes joined
-- into one long one, © sits centered in its parentheses' room, and ® and ™
-- sit right against the word they belong to.
-- The line under the cursor shows what was typed.
--
-- Not in code (fenced, inline, or >> code blocks), math, "---" and longer runs,
-- table borders, HTML, links' addresses, the marks of a --strikethrough-- (markdown.lua), or
-- what looks like an option ("--help": "--" after a
-- space or the line start and right before a letter or digit). Called by
-- render.lua on every render.

local M = {}

local SUPERSCRIPT = { "⁰", "¹", "²", "³", "⁴", "⁵", "⁶", "⁷", "⁸", "⁹" }
local SUBSCRIPT = { "₀", "₁", "₂", "₃", "₄", "₅", "₆", "₇", "₈", "₉" }
local ARROWS = { ["⟸"] = "⇐", ["⟹"] = "⇒", ["⟺"] = "⇔", ["⟼"] = "↦" }

-- The fractions with a character of their own.
local FRACTIONS = {}
for fraction in ("1/2 1/3 2/3 1/4 3/4 1/5 2/5 3/5 4/5 1/6 5/6 1/7 1/8 3/8 5/8 7/8 1/9 1/10"):gmatch("%S+") do
  FRACTIONS[fraction] = true
end

-- Byte ranges of `code`, $math$, <html> and links' addresses in a line, to leave alone.
local function protected(line)
  local ranges = {}
  for _, span in ipairs(require("notedown.pieces").math(line)) do ranges[#ranges + 1] = span end
  for _, pattern in ipairs({ "()`+.-`+()", "()<[%a/!][^>]*>()", "%]()%b()()", "()https?://[^%s<>]+()" }) do
    for from, to in line:gmatch(pattern) do ranges[#ranges + 1] = { from, to - 1 } end
  end
  return ranges
end

local function inside(ranges, pos)
  for _, range in ipairs(ranges) do
    if pos >= range[1] and pos <= range[2] then return true end
  end
  return false
end

local function digits(number, table_)
  return (number:gsub("%d", function(d) return table_[tonumber(d) + 1] end))
end

-- The replacements in one line: { byte (1-based), bytes covered, text }.
local replacements = require("notedown.memo")(function(line)
  local ranges = protected(line)
  local out = {}
  local function put(pos, len, text)
    if not inside(ranges, pos) then out[#out + 1] = { pos, len, text } end
  end

  -- Dashes.
  local struck = {}
  for _, strike in ipairs(require("notedown.markdown").strikes(line)) do
    struck[strike[1]], struck[strike[2] - 2] = true, true
  end
  local start = 1
  while true do
    local pos = line:find("--", start, true)
    if not pos then break end
    local before, after = line:sub(pos - 1, pos - 1), line:sub(pos + 2, pos + 2)
    if before ~= "-" and after ~= "-" and after ~= ">"
        and not (before == "!" and line:sub(pos - 2, pos - 2) == "<")
        and not ((pos == 1 or before:match("%s")) and after:match("%w"))
        and not struck[pos] then
      put(pos, 2, "——")
    end
    start = pos + 2
    while line:sub(start, start) == "-" do start = start + 1 end
  end

  -- Quotes: opening after the line start, a space, an opening bracket or a
  -- dash; an apostrophe between letters; closing otherwise. A ' right before a
  -- digit after a space ('90s) is an apostrophe too.
  -- The marks of *bold* and the like before one don't count, and a quote right after one
  -- that opens does too.
  local opened
  for pos, char in line:gmatch("()([\"'])") do
    local start = #line:sub(1, pos - 1):gsub("[*_=]+$", "") + 1
    local before, after = line:sub(start - 1, start - 1), line:sub(pos + 1, pos + 1)
    local opens = start == 1 or before:match("[%s%(%[{—%-]") ~= nil or opened == start - 1
    opened = opens and pos or nil
    local text
    if char == '"' then
      text = opens and "“" or "”"
    elseif before:match("%w") and after:match("%w") then
      text = "’"
    elseif opens and after:match("%d") then
      text = "’"
    else
      text = opens and "‘" or "’"
    end
    put(pos, 1, text)
  end

  -- Fractions: digits/digits on their own, not a date (11/08/2026) or a path.
  for pos, num, den in line:gmatch("()(%d+)/(%d+)") do
    local before = line:sub(pos - 1, pos - 1)
    local after = line:sub(pos + #num + 1 + #den, pos + #num + 1 + #den)
    if not before:match("[%w/.]") and not after:match("[%w/]") and not (after == "." and
        line:sub(pos + #num + #den + 2, pos + #num + #den + 2):match("%d")) and FRACTIONS[num .. "/" .. den] then
      put(pos, #num + 1 + #den, digits(num, SUPERSCRIPT) .. "⁄" .. digits(den, SUBSCRIPT))
    end
  end

  -- Symbols: © centered in the room its letters took; ® and ™ against the word.
  for pos in line:gmatch("()%([cC]%)") do
    if line:sub(pos + 3):match("^%s*%d%d%d%d%f[%D]") then put(pos, 3, " © ") end
  end
  for pos in line:gmatch("()%(r%)") do
    -- (two letters or more, one a capital)
    local name = line:sub(1, pos - 1):match("[%w\128-\255]+$") or ""
    if name:match("%a[%w\128-\255]") and name:match("%u") then put(pos, 3, "®  ") end
  end
  for pos in line:gmatch("()%([tT][mM]%)") do put(pos, 4, "™   ") end

  -- Long arrows, as their one-column forms.
  for pos, arrow in line:gmatch("()(\226\159[\184-\188])") do
    if ARROWS[arrow] then put(pos, #arrow, ARROWS[arrow]) end
  end

  return out
end)

-- The text with the same replacements, for drawing elsewhere (heading images,
-- which can use a one-column dash).
function M.smarten(text)
  local list = vim.list_slice(replacements(text))
  table.sort(list, function(a, b) return a[1] > b[1] end)
  for _, r in ipairs(list) do
    local replacement = r[3] == "——" and "—" or vim.trim(r[3])
    text = text:sub(1, r[1] - 1) .. replacement .. text:sub(r[1] + r[2])
  end
  return text
end

-- Marks for render.lua. Not in fences or lines that aren't markdown (scan,
-- blocks.lua), or indented code: a line indented 4 or more that isn't in a
-- list (in one, it's a nested item or more of an item's text). A list runs
-- from an item until a line that's not indented after a blank one.
function M.marks(scan, add)
  local in_list, blank_before = false, true
  for i, line in ipairs(scan.lines) do
    local row = i - 1
    local blank = not line:find("%S")
    if line:match("^%s*[-*+]%s") or line:match("^%s*%d+[.)]%s") then
      in_list = true
    elseif not blank and blank_before and not line:match("^%s") then
      in_list = false
    end
    blank_before = blank
    local code = line:match("^    ") and not in_list
    if not scan.fenced[row] and not scan.verbatim[row] and (line:find("[%-\"'/%(]") or line:find("\226\159", 1, true))
        and not line:match("^[%s|:%-]+$") and not code then
      for _, r in ipairs(replacements(line)) do
        add(row, r[1] - 1, true, {
          end_col = r[1] - 1 + r[2],
          virt_text = { { r[3] } },
          virt_text_pos = "overlay",
          hl_mode = "combine",
        })
      end
    end
  end
end

return M
