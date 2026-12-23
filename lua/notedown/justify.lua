-- Justified paragraphs in rendered notes, as in a newspaper: a wrapped line
-- that's at least THRESHOLD full is stretched to the window's right edge by
-- spreading extra spaces between its words. Emptier lines than that are left
-- alone, so gaps stay small.
--
-- Where lines break is chosen for the whole paragraph at once, the way TeX
-- does (Knuth and Plass): of all the ways to break it, the one whose lines are
-- most evenly full, so one line taking a word early can spare another a wide
-- gap. A paragraph never ends with one word alone on its last line when moving
-- a second word down can avoid it.
--
-- Nvim can't justify, so this plans where each line breaks and puts the extra
-- spaces in as virtual text. Every planned line, stretched or not, is made
-- exactly one column short of the window, so nvim's word wrap ('linebreak')
-- breaks exactly there: the space after the last word takes the last column.
-- That keeps the plan right without measuring the screen.
--
-- Only plain paragraphs, in >> note blocks too: not lists, quotes, headings,
-- tables, indented lines, >> code, latex, tikz or mermaid blocks, and not lines with
-- markup whose rendered width differs from its text (emphasis, code, links,
-- math, ==highlights==, --strikethroughs--, HTML); those with math that wrap are in
-- paragraphs.lua. The line under the cursor shows as typed.
-- Called by render.lua on every render.

local memo = require("notedown.memo")

local M = {}

M.THRESHOLD = 0.8

-- Characters notedown hides or replaces, or that start markdown blocks.
local MARKUP = "[%*_`%[%]%$<>|\\~\t]"

local function eligible(line)
  return line:match("^%S") ~= nil
    and not line:match("^[-*+]%s") and not line:match("^%d+[.)]%s")
    and not line:match("^#") and not line:match("^>")
    and not line:find(MARKUP) and not line:find("==", 1, true)
    and #require("notedown.markdown").strikes(line) == 0
end

-- The line as tokens nvim may break after: a word up to a space, or up to a
-- 'breakat' character followed by a non-'breakat' one (nvim can break after
-- the "-" in "machine-language"). Each has its width, the spaces after it,
-- and the byte where those spaces start.
local function tokens(line)
  local breakat = vim.o.breakat
  local function is_break(char) return char ~= "" and breakat:find(char, 1, true) ~= nil end
  local list = {}
  local chars = vim.fn.split(line, [[\zs]])
  local byte = 0
  local text = ""
  for index, char in ipairs(chars) do
    local next_char = chars[index + 1] or ""
    if char == " " then
      if text ~= "" then
        list[#list + 1] = { w = vim.api.nvim_strwidth(text), gap = 0, gap_byte = byte }
        text = ""
      end
      local last = list[#list]
      if last then last.gap = last.gap + 1 end
    else
      text = text .. char
      if is_break(char) and next_char ~= " " and next_char ~= "" and not is_break(next_char) then
        list[#list + 1] = { w = vim.api.nvim_strwidth(text), gap = 0, gap_byte = byte + #char }
        text = ""
      end
    end
    byte = byte + #char
  end
  if text ~= "" then list[#list + 1] = { w = vim.api.nvim_strwidth(text), gap = 0, gap_byte = byte } end
  return list
end

-- Cost of a line break plan, per line: how unevenly full it is. A line's
-- spare columns, shared out over its gaps, squared, so one wide gap costs more
-- than several narrow ones. A line with no gap to stretch costs more again.
local WIDOW = 1000 -- a last line of one word, when the paragraph has more
local function line_cost(used, gaps, fit, last, words, total)
  if last then return (words == 1 and total > 1) and WIDOW or 0 end
  local spare = fit - used
  if gaps == 0 then return 3 * spare * spare end
  return spare * spare / gaps
end

-- The paragraph's tokens split into lines: the plan with the lowest total cost
-- among all whose lines fit in fit columns.
-- With greedy, each line just takes the words that fit, as nvim's do.
function M.break_lines(list, fit, greedy)
  local n = #list
  if greedy then
    local lines, used = {}, math.huge
    for _, token in ipairs(list) do
      if used + token.w > fit then
        lines[#lines + 1], used = {}, 0
      end
      table.insert(lines[#lines], token)
      used = used + token.w + token.gap
    end
    return lines
  end
  local best, from = { [0] = 0 }, {}
  for j = 1, n do
    best[j] = math.huge
    local used, gaps = 0, 0
    for i = j, 1, -1 do
      -- The line list[i..j]: its width, without the spaces after its last token.
      used = used + list[i].w
      if i < j then
        used = used + list[i].gap
        if list[i].gap > 0 then gaps = gaps + 1 end
      end
      if used > fit and i < j then break end -- a lone over-long word still gets a line
      local cost = best[i - 1] + line_cost(used, gaps, fit, j == n, j - i + 1, n)
      if cost < best[j] then
        best[j], from[j] = cost, i
      end
    end
  end
  local lines, j = {}, n
  while j > 0 do
    table.insert(lines, 1, vim.list_slice(list, from[j], j))
    j = from[j] - 1
  end
  return lines
end

-- The spaces to add after each token of a line, by its place in it, for the line to
-- be fit columns wide: nil if it's too short to stretch. And how many it's short.
function M.stretch(list, fit)
  local used, gaps = 0, {}
  for k, token in ipairs(list) do
    used = used + token.w
    if k < #list then
      used = used + token.gap
      if token.gap > 0 then gaps[#gaps + 1] = k end
    end
  end
  local missing = fit - used
  if missing <= 0 then return {}, 0 end
  if #gaps == 0 or used / fit < M.THRESHOLD then return nil, missing end
  -- Spread evenly along the line, not bunched at its start.
  local extra = {}
  for i, k in ipairs(gaps) do
    extra[k] = math.floor(i * missing / #gaps + 0.5) - math.floor((i - 1) * missing / #gaps + 0.5)
  end
  return extra, missing
end

-- Extra spaces for one line: { byte, count } pairs, none for a line that isn't
-- a paragraph wider than width.
local function plan(line, width)
  local fit = width - 1
  if #line <= fit or not eligible(line) or vim.api.nvim_strwidth(line) <= fit then return {} end
  local lines = M.break_lines(tokens(line), fit)
  if #lines < 2 then return {} end

  local extra = {}
  for n, toks in ipairs(lines) do
    -- Every line ends a column short of the window, the same column even when
    -- it breaks inside a word (after a "-"), with no space after it.
    local spaces, missing = M.stretch(toks, fit)
    if spaces then
      for k, token in ipairs(toks) do
        if (spaces[k] or 0) > 0 then extra[#extra + 1] = { token.gap_byte, spaces[k] } end
      end
    elseif n < #lines then
      -- Too short to stretch: fill the end with spaces, so the line still
      -- breaks where planned.
      extra[#extra + 1] = { toks[#toks].gap_byte, missing }
    end
  end
  return extra
end

-- plan, remembered by width (and 'breakat', which it follows) and line. A few
-- widths are kept: a window being resized goes through many.
local plans, widths = {}, 0
local function planned(line, width)
  local key = width .. vim.o.breakat
  if not plans[key] then
    if widths >= 8 then plans, widths = {}, 0 end
    plans[key], widths = memo(function(text) return plan(text, width) end), widths + 1
  end
  return plans[key](line)
end

-- Marks for render.lua. Not in fences, lines that aren't markdown or boxed
-- blocks (scan, blocks.lua). A line in a >> note block starts after its bars on every
-- screen line, and its added spaces are on the block's tint.
function M.marks(buf, scan, add)
  local win = require("notedown.window").of(buf)
  if not win or not vim.wo[win].wrap or not vim.wo[win].linebreak then return end
  -- In windows of other widths the lines break elsewhere, and the spaces would be in the
  -- middle of them: then none are added. (One column more is too little for another word.)
  local width, widest = require("notedown.window").columns(buf)
  if width < 20 or widest > width + 1 then return end

  for i, line in ipairs(scan.lines) do
    local row = i - 1
    local note = scan.note[row]
    local indent = scan.indent[row] or 0
    if #line >= width - indent and not scan.fenced[row] and not scan.verbatim[row] and not scan.box[row] then
      for _, space in ipairs(planned(line, width - indent)) do
        add(row, space[1], true, {
          virt_text = { { (" "):rep(space[2]), note and note.bg } },
          virt_text_pos = "inline",
        })
      end
    end
  end
end

return M
