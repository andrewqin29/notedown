-- Shows typographic punctuation in place of what was typed. The file itself isn't
-- changed.
--
--   --            ——   a dash
--   "x" 'x' it's  “x” ‘x’ it’s
--   1/2 3/4       ¹⁄₂ ³⁄₄  common fractions only, so not 24/7
--   (c) 2026      ©    only before a year, so that lists of (a), (b), (c) work
--   Acme(r)       ®    only after a capitalized name, so not f(r)
--   (tm)          ™
--   ⟸ ⟹ ⟺ ⟼      ⇐ ⇒ ⇔ ↦  long arrows, because terminals often draw them two
--                       columns wide, over the next character
--
-- A replacement takes up exactly as many columns as the original. Neovim wraps lines by
-- their typed length, so anything shorter would break justified text. That's why the
-- dash is two em dashes, and why © and ™ have spaces beside them.
--
-- Skipped: code, math, HTML, link addresses, table borders, the marks of
-- --strikethrough--, runs like "---", and options like "--help".

local M = {}

local SUPERSCRIPT = { "⁰", "¹", "²", "³", "⁴", "⁵", "⁶", "⁷", "⁸", "⁹" }
local SUBSCRIPT = { "₀", "₁", "₂", "₃", "₄", "₅", "₆", "₇", "₈", "₉" }
local ARROWS = { ["⟸"] = "⇐", ["⟹"] = "⇒", ["⟺"] = "⇔", ["⟼"] = "↦" }

-- Only fractions that Unicode has a character for.
local FRACTIONS = {}
for fraction in ("1/2 1/3 2/3 1/4 3/4 1/5 2/5 3/5 4/5 1/6 5/6 1/7 1/8 3/8 5/8 7/8 1/9 1/10"):gmatch("%S+") do
  FRACTIONS[fraction] = true
end

-- The byte ranges of `code`, $math$, <html> and link addresses, which are left alone.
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

-- The replacements in a line, each { byte (from 1), length in bytes, new text }.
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

  -- Quotes. One opens at the start of a line or after a space, an opening bracket, a
  -- dash or another opening quote. Otherwise it closes. Between letters, or in '90s, a
  -- ' is an apostrophe. Any *bold*, _italic_ or ==highlight== marks just before a quote
  -- are ignored.
  local opened
  for pos, char in line:gmatch("()([\"'])") do
    local quote = #line:sub(1, pos - 1):gsub("[*_=]+$", "") + 1 -- where it starts, with those marks
    local before, after = line:sub(quote - 1, quote - 1), line:sub(pos + 1, pos + 1)
    local opens = quote == 1 or before:match("[%s%(%[{—%-]") ~= nil or opened == quote - 1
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

  -- Fractions. Not dates (11/08/2026) or paths.
  for pos, num, den in line:gmatch("()(%d+)/(%d+)") do
    local before = line:sub(pos - 1, pos - 1)
    local after = line:sub(pos + #num + 1 + #den, pos + #num + 1 + #den)
    if not before:match("[%w/.]") and not after:match("[%w/]") and not (after == "." and
        line:sub(pos + #num + #den + 2, pos + #num + #den + 2):match("%d")) and FRACTIONS[num .. "/" .. den] then
      put(pos, #num + 1 + #den, digits(num, SUPERSCRIPT) .. "⁄" .. digits(den, SUBSCRIPT))
    end
  end

  -- Symbols, padded with spaces to the length of what was typed.
  for pos in line:gmatch("()%([cC]%)") do
    if line:sub(pos + 3):match("^%s*%d%d%d%d%f[%D]") then put(pos, 3, " © ") end
  end
  for pos in line:gmatch("()%(r%)") do
    -- Only after a name: at least two letters, one of them a capital.
    local name = line:sub(1, pos - 1):match("[%w\128-\255]+$") or ""
    if name:match("%a[%w\128-\255]") and name:match("%u") then put(pos, 3, "®  ") end
  end
  for pos in line:gmatch("()%([tT][mM]%)") do put(pos, 4, "™   ") end

  -- Long arrows become short ones.
  for pos, arrow in line:gmatch("()(\226\159[\184-\188])") do
    if ARROWS[arrow] then put(pos, #arrow, ARROWS[arrow]) end
  end

  return out
end)

-- Makes the same replacements in a string. For heading images, where width doesn't
-- matter, so a dash is a single em dash.
function M.smarten(text)
  local list = vim.list_slice(replacements(text))
  table.sort(list, function(a, b) return a[1] > b[1] end)
  for _, r in ipairs(list) do
    local replacement = r[3] == "——" and "—" or vim.trim(r[3])
    text = text:sub(1, r[1] - 1) .. replacement .. text:sub(r[1] + r[2])
  end
  return text
end

-- Adds the marks for render.lua. Skips code, including indented code: a line indented
-- by 4 or more that isn't part of a list. A list ends at the first unindented line
-- after a blank one.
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
