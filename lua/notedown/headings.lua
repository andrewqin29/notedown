-- Lists a note's headings, for the breadcrumb, the table of contents and heading
-- images. Each is { row (from 0), level (number of #s), text (plain) }. Lines starting
-- with # in code or >> blocks don't count. The list is cached until the note changes.

local M = {}

-- Prepares a heading's text for drawing as an image (images/convert.lua). Markup and
-- closing #s are removed, and punctuation is made typographic. Control characters
-- are used:
--
--   \2 and a letter  where a style starts or ends: h highlight, i italic,
--                    s strikethrough, u underline
--   \3               a literal $, since $math$ is left as typed
--
-- and \1 for what's set aside. Any in the note itself are dropped.
M.marked = require("notedown.memo")(function(text)
  text = text:gsub("[\1-\3]", "")
  text = text:gsub("%s+#+%s*$", "") -- closing #s
  local kept = {}
  local function keep(part)
    kept[#kept + 1] = part
    return "\1" .. #kept .. "\1"
  end
  -- Set aside code, math and escaped characters, so that the steps below don't change
  -- them.
  text = text:gsub("(`+)(.-)%1", function(_, code) return keep((code:gsub("%$", "\3"))) end)
  local spans = require("notedown.pieces").math(text)
  for i = #spans, 1, -1 do
    local from, to = spans[i][1], spans[i][2]
    text = text:sub(1, from - 1) .. keep(text:sub(from, to)) .. text:sub(to + 1)
  end
  text = text:gsub("\\(%p)", function(char) return keep(char == "$" and "\3" or char) end):gsub("%$", "\3")
  text = text:gsub("!?%[([^%[%]]*)%]%b()", "%1")
  text = require("notedown.typography").smarten(text)

  local function style(ranges, letter, length)
    for i = #ranges, 1, -1 do
      local from, to = ranges[i][1], ranges[i][2] -- `to` is just past the end
      local mark = letter and "\2" .. letter or ""
      text = text:sub(1, from - 1) .. mark .. text:sub(from + length, to - length - 1) .. mark .. text:sub(to)
    end
  end
  local markdown = require("notedown.markdown")
  style(markdown.strikes(text), "s", 2)
  style(markdown.underlines(text), "u", 2)
  style(markdown.highlights(text), "h", 2)
  style(markdown.emphasis(text, "*"), nil, 1) -- bold is dropped, as headings already are
  style(markdown.emphasis(text, "_"), "i", 1)
  text = vim.trim(text)
  -- Put back what was set aside. Repeated, since code and math can be nested in each
  -- other.
  local count = 1
  while count > 0 do
    text, count = text:gsub("\1(%d+)\1", function(i) return kept[tonumber(i)] end)
  end
  return text
end)

-- A heading as plain text, without markup or footnotes.
M.plain = require("notedown.memo")(function(text)
  text = text:gsub("[\1-\3]", "")
  -- Set code aside first, so that something like [^1] in it isn't taken for a footnote.
  local code = {}
  text = text:gsub("(`+)(.-)%1", function(ticks, inside)
    code[#code + 1] = ticks .. inside .. ticks
    return "\1" .. #code .. "\1"
  end)
  text = text:gsub("(\\?)(%[%^[^%]%s]+%])", function(slash, ref) return slash ~= "" and slash .. ref or "" end)
  text = text:gsub("\1(%d+)\1", function(i) return code[tonumber(i)] end)
  return vim.trim((M.marked(text):gsub("\2%a", ""):gsub("\3", "$")))
end)

local cache = {} -- by buffer: { tick, list }

function M.list(buf)
  if buf == 0 then buf = vim.api.nvim_get_current_buf() end
  local tick = vim.api.nvim_buf_get_changedtick(buf)
  if cache[buf] and cache[buf].tick == tick then return cache[buf].list end

  local scan = require("notedown.blocks").scan(buf)
  local list = {}
  for i, line in ipairs(scan.lines) do
    local row = i - 1
    if not scan.fenced[row] and not scan.block[row] then
      local hashes, text = line:match("^(#+)%s+(.-)%s*$")
      if hashes and #hashes <= 6 then
        list[#list + 1] = { row = row, level = #hashes, text = M.plain(text) }
      end
    end
  end
  cache[buf] = { tick = tick, list = list }
  return list
end

-- The index in `list` of the heading that `row` (from 0) falls under, or nil if it's
-- above the first one.
function M.current(list, row)
  local index
  for i, heading in ipairs(list) do
    if heading.row > row then break end
    index = i
  end
  return index
end

vim.api.nvim_create_autocmd("BufWipeout", {
  group = vim.api.nvim_create_augroup("notedown.headings", { clear = true }),
  callback = function(ev) cache[ev.buf] = nil end,
})

return M
