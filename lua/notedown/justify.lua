-- Justifies paragraphs by adding spaces between words, as virtual text. A line less
-- than THRESHOLD full isn't stretched, so the gaps stay small.
--
-- Line breaks are chosen for the whole paragraph at once, as TeX does (the Knuth-Plass
-- algorithm), so that all its lines are about equally full. It also avoids leaving one
-- word alone on the last line.
--
-- Neovim still does the wrapping, with 'linebreak'. Every line is planned to end
-- exactly one column before the window's edge, which makes Neovim break it at the same
-- place.
--
-- Only plain paragraphs are justified. Lines with markup are skipped, since their shown
-- width differs from the typed one; paragraphs.lua handles those with math.

local memo = require("notedown.memo")

local M = {}

M.THRESHOLD = 0.8

-- Characters of markup that notedown hides or replaces.
local MARKUP = "[%*_`%[%]%$<>|\\~\t]"

local function eligible(line)
  return line:match("^%S") ~= nil
    and not line:match("^[-*+]%s") and not line:match("^%d+[.)]%s")
    and not line:match("^#") and not line:match("^>")
    and not line:find(MARKUP) and not line:find("==", 1, true)
    and #require("notedown.markdown").strikes(line) == 0
end

-- Splits a line into the pieces Neovim can break between: words, and parts of words
-- after a 'breakat' character, such as "machine-" in "machine-language". Each has w
-- (its width), gap (the spaces after it) and gap_byte (where they start).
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

-- The cost of a line in a plan: its spare columns, squared, divided over its gaps. One
-- wide gap costs more than several narrow ones, and a line without gaps costs the most.
local WIDOW = 1000 -- a last line of a single word
local function line_cost(used, gaps, fit, last, words, total)
  if last then return (words == 1 and total > 1) and WIDOW or 0 end
  local spare = fit - used
  if gaps == 0 then return 3 * spare * spare end
  return spare * spare / gaps
end

-- Splits the tokens into lines of at most `fit` columns, at the lowest total cost. With
-- `greedy`, each line takes as many words as fit, like Neovim's own wrapping.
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
      -- The width of a line from token i to j, without the spaces at its end.
      used = used + list[i].w
      if i < j then
        used = used + list[i].gap
        if list[i].gap > 0 then gaps = gaps + 1 end
      end
      if used > fit and i < j then break end -- a word too long for any line gets its own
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

-- How many spaces to add after each token to make the line `fit` columns wide, or nil
-- if it's too short to stretch. Also returns how many columns it's short.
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
  -- Spread them along the line, rather than bunched at the start.
  local extra = {}
  for i, k in ipairs(gaps) do
    extra[k] = math.floor(i * missing / #gaps + 0.5) - math.floor((i - 1) * missing / #gaps + 0.5)
  end
  return extra, missing
end

-- The spaces to add to a line, as { byte, count } pairs. Empty if it isn't a paragraph
-- that wraps.
local function plan(line, width)
  local fit = width - 1
  if #line <= fit or not eligible(line) or vim.api.nvim_strwidth(line) <= fit then return {} end
  local lines = M.break_lines(tokens(line), fit)
  if #lines < 2 then return {} end

  local extra = {}
  for n, toks in ipairs(lines) do
    -- Every line ends at the same column, even one that breaks after a "-".
    local spaces, missing = M.stretch(toks, fit)
    if spaces then
      for k, token in ipairs(toks) do
        if (spaces[k] or 0) > 0 then extra[#extra + 1] = { token.gap_byte, spaces[k] } end
      end
    elseif n < #lines then
      -- Too short to stretch. Add the spaces at its end, so that it still breaks here.
      extra[#extra + 1] = { toks[#toks].gap_byte, missing }
    end
  end
  return extra
end

-- plan(), cached by width, 'breakat' and line. Only a few widths are kept, since
-- resizing a window goes through many.
local plans, widths = {}, 0
local function planned(line, width)
  local key = width .. vim.o.breakat
  if not plans[key] then
    if widths >= 8 then plans, widths = {}, 0 end
    plans[key], widths = memo(function(text) return plan(text, width) end), widths + 1
  end
  return plans[key](line)
end

-- Adds the marks for render.lua. In a >> note, lines are narrower and the added spaces
-- have the block's background.
function M.marks(buf, scan, add)
  if not require("notedown.config").get("justify") then return end
  local win = require("notedown.window").of(buf)
  if not win or not vim.wo[win].wrap or not vim.wo[win].linebreak then return end
  -- In a window of another width the lines break elsewhere, and the added spaces would
  -- show in the middle of them. So nothing is justified then. A difference of one
  -- column is fine.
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
