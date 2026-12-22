-- The headings of a note, for the breadcrumb, the outline and
-- heading images: each
-- { row (0-based), level (number of #s), text (plain) }, in order. Not "# ..."
-- lines in fenced code or >> blocks. Worked out again only after a change.

local M = {}

-- A heading as plain text: emphasis and code marks dropped, punctuation made
-- typographic (typography.lua).
-- $math$ is left as typed.
M.plain = require("notedown.memo")(function(text)
  text = text:gsub("%s+#+%s*$", "") -- closing #s
  local spans = require("notedown.pieces").math(text)
  local math = {}
  for i = #spans, 1, -1 do
    local from, to = spans[i][1], spans[i][2]
    math[i] = text:sub(from, to)
    text = text:sub(1, from - 1) .. "\1" .. i .. "\1" .. text:sub(to + 1)
  end
  text = text:gsub("`", ""):gsub("%*%*", ""):gsub("__", "")
  text = text:gsub("%f[%w%*]%*(.-)%*", "%1"):gsub("%[(.-)%]%b()", "%1")
  text = vim.trim(require("notedown.typography").smarten(text))
  return (text:gsub("\1(%d+)\1", function(i) return math[tonumber(i)] end))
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

-- The index in list of the heading of the section holding row (0-based), or
-- nil before the first heading.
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
