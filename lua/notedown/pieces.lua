-- Text as it shows, for drawing it somewhere else than over its line (tables.lua,
-- paragraphs.lua): pieces { text, groups, width, image }, groups being its
-- highlights and image whether it's math's.

local layout = require("notedown.images.layout")
local store = require("notedown.images.store")
local terminal = require("notedown.images.terminal")

local M = {}

local PICTURE = "\u{f03e} "
local CODE = "@markup.raw.notedown_inline"

-- The $math$ in a text, as { from, to, tex }, bytes from 1: no space inside the
-- $s, and no digit after them, so "$5 or $6" and "$5-$10" are prices. A $ that can't
-- start math is only a $, and so is one after a \\, in `code`, or next to another.
function M.math(text)
  local list, start = {}, 1
  if not text:find("$", 1, true) then return list end
  -- (but $`x`$ is math)
  local masked = text:gsub("()(`+)(.-)%2()", function(from, ticks, inside, to)
    if text:sub(from - 1, from - 1) == "$" and text:sub(to, to) == "$" then return nil end
    return ticks .. ("`"):rep(#inside) .. ticks
  end)
  masked = masked:gsub("\\[\\$]", "``"):gsub("%$%$+", function(all) return ("`"):rep(#all) end)
  while true do
    local from = masked:find("$", start, true)
    if not from then return list end
    local to = masked:find("^%S", from + 1) and masked:find("$", from + 1, true)
    if not to or masked:find("^%s", to - 1) then
      start = from + 1
    elseif masked:find("^%d", to + 1) then
      start = to + 1 -- (a price too)
    else
      list[#list + 1] = { from, to, vim.trim(text:sub(from + 1, to - 1)) }
      start = to + 1
    end
  end
end

-- What markdown's parser finds in a text: { from, to, group, conceal } each,
-- bytes from 1.
local parsed = require("notedown.memo")(function(text)
  local out = {}
  local ok, query = pcall(vim.treesitter.query.get, "notedown_inline", "highlights")
  if not ok or not query then return out end
  local root = vim.treesitter.get_string_parser(text, "notedown_inline"):parse()[1]:root()
  for id, node, metadata in query:iter_captures(root, text) do
    local name = query.captures[id]
    local _, _, from, _, _, to = node:range(true)
    local conceal = metadata.conceal or metadata[id] and metadata[id].conceal
    local colors = not name:find("^_") and name ~= "spell" and name ~= "nospell" and name ~= "conceal"
    out[#out + 1] = { from + 1, to, colors and "@" .. name .. ".notedown_inline" or nil, conceal }
  end
  return out
end)

-- The bytes from to to of a line as pieces, and their width. marks are the ones
-- the parts of notedown have for the line; spans is the math in it, as in M.math but
-- in the line's bytes; picture gives the piece that shows some, or nil to leave it
-- as typed; group is a highlight for all of it.
function M.render(line, from, to, marks, spans, picture, group)
  local text = line:sub(from, to)
  -- By byte: its highlights, whether it's hidden, and the pieces in its place, or
  -- before it.
  local groups, hidden, instead, before = {}, {}, {}, {}
  for i = 1, #text do groups[i] = { group } end
  local function color(a, b, name)
    for i = math.max(a, 1), math.min(b, #text) do groups[i][#groups[i] + 1] = name end
  end
  local function replace(a, b, pieces)
    if a < 1 or b > #text then return end
    for i = a, b do hidden[i], instead[i] = true, nil end
    instead[a] = pieces
  end

  for _, found in ipairs(text ~= "" and parsed(text) or {}) do
    if found[3] then color(found[1], found[2], found[3]) end
    if found[4] then replace(found[1], found[2], found[4] ~= "" and { { found[4] } } or nil) end
  end
  for _, mark in ipairs(marks) do
    local opts = mark.opts
    local a, b = mark.col + 2 - from, (opts.end_col or 0) + 1 - from
    if opts.hl_group then color(a, b, opts.hl_group) end
    if opts.end_col and mark.typed and b >= a then
      local pieces = opts.virt_text
      if pieces and opts.virt_text_pos == "overlay" and a >= 1 then
        -- (what it doesn't cover still shows)
        local over = 0
        for _, piece in ipairs(pieces) do over = over + vim.api.nvim_strwidth(piece[1]) end
        local rest = vim.api.nvim_strwidth(text:sub(a, b)) - over
        if rest > 0 then pieces = vim.list_extend({ unpack(pieces) }, { { (" "):rep(rest) } }) end
      end
      replace(a, b, pieces)
    elseif not opts.end_col and opts.virt_text and opts.virt_text_pos == "inline" and a >= 1 and a <= #text then
      before[a] = vim.list_extend(before[a] or {}, opts.virt_text)
    end
  end
  for at in text:gmatch("()\\|") do replace(at, at, nil) end
  for at in text:gmatch("()!%[[^%]]*%]%b()") do replace(at, at, { { PICTURE, "NotedownImageAnchor" } }) end
  for _, span in ipairs(spans) do
    local a, b = span[1] + 1 - from, span[2] + 1 - from
    if a >= 1 and b <= #text and not vim.list_contains(groups[a], CODE) then
      for i = a, b do hidden[i], instead[i] = nil, nil end
      local piece = picture(span[3])
      if piece then replace(a, b, { piece }) end
    end
  end

  local pieces, width = {}, 0
  local function put(new)
    local last = pieces[#pieces]
    if last and not last.image and not new.image and vim.deep_equal(last[2], new[2]) then
      last[1] = last[1] .. new[1]
    else
      pieces[#pieces + 1] = new
    end
  end
  for i = 1, #text do
    for _, piece in ipairs(before[i] or {}) do put({ piece[1], { piece[2] } }) end
    for _, piece in ipairs(instead[i] or {}) do
      if piece.image then
        put(piece)
      else
        local all = vim.list_slice(groups[i])
        all[#all + 1] = piece[2]
        put({ piece[1], all })
      end
    end
    if not hidden[i] then put({ text:sub(i, i), groups[i] }) end
  end
  for _, piece in ipairs(pieces) do
    piece[3] = piece[3] or vim.api.nvim_strwidth(piece[1])
    width = width + piece[3]
  end
  return pieces, width
end

-- A piece as virtual text.
function M.chunk(piece) return { piece[1], #piece[2] > 0 and piece[2] or nil } end

-- A line of virtual text as it is on a callout's tint, or none's: with `code` in the
-- callout's color for it.
function M.on_tint(kind, line)
  if not kind then return line end
  return vim.tbl_map(function(chunk)
    if not chunk[2] then return { chunk[1], kind.text } end
    if type(chunk[2]) ~= "table" or not vim.list_contains(chunk[2], CODE) then return chunk end
    return { chunk[1], vim.list_extend(vim.list_slice(chunk[2]), { kind.shade }) }
  end, line)
end

-- Virtual lines as they are in the callouts, after their bars.
function M.in_callouts(callouts, indent, lines)
  if #callouts == 0 then return lines end
  return vim.tbl_map(function(line)
    line = M.on_tint(callouts[#callouts].kind, line)
    return layout.in_callouts(callouts, vim.list_extend({ { (" "):rep(indent) } }, line))
  end, lines)
end

-- By buffer: the images of math in it, { image, width, height, whether it stands in for
-- one being made }, the rows with math that isn't made yet, being far from the window, the
-- color it's in, and store.lua's epoch.
local used, far, colors, epochs = {}, {}, {}, {}

local function math_color() return require("notedown.highlights").get("NotedownMath").fg or 0 end

-- Before the buffer's marks are made again.
function M.start(buf) used[buf], far[buf], colors[buf], epochs[buf] = {}, {}, math_color(), store.epoch end

-- What gives the piece that shows math on the row, in a window with that many
-- columns: nil while it's being made, after which again is called. Far from the
-- window (near says if it is) only math made before shows. color is a highlight group for it.
function M.pictures(buf, row, columns, near, again, color)
  return function(tex)
    local source = { kind = "inline", text = tex, color = color }
    local image, stands_in
    if near(row) then
      image, stands_in = store.get(source, columns, again)
    else
      image, stands_in = store.made(source, columns)
      if not image or stands_in then far[buf][row] = true end
    end
    if image and image.state == "failed" then return { "$" .. tex .. "$", "NotedownError" } end
    if not image or image.state ~= "ready" then return nil end
    local width, height = store.size(image, math.min(columns, layout.MAX), 1, true)
    table.insert(used[buf], { image, width, height, stands_in })
    return { layout.placeholders(width, height)[1], { store.show(image, width, height) }, width, image = true }
  end
end

-- fn(), given what it gave before for the same key (and size of the terminal's
-- cells), if all the math in it was made by then: a line that hasn't changed
-- isn't worked out again. All of it is forgotten at LIMIT keys.
local LIMIT = 5000
local results, count = {}, 0

function M.remembered(buf, key, fn)
  local cell = terminal.cell()
  key = table.concat({ cell.width, cell.height, colors[buf], key }, " ")
  local images = used[buf]
  local kept = results[key] ~= nil
  for _, image in ipairs(kept and results[key].images or {}) do kept = kept and not store.gone(image[1]) end
  if kept then
    vim.list_extend(images, results[key].images)
    return results[key].value
  end
  local before = #images
  local value, complete = fn()
  for i = before + 1, #images do complete = complete and not images[i][4] end
  if complete then
    if count >= LIMIT then results, count = {}, 0 end
    results[key], count = { value = value, images = vim.list_slice(images, before + 1) }, count + 1
  end
  return value
end

-- Called on every draw: send the images the terminal dropped again. Whether
-- the marks are to be made again: math that wasn't made is near now, or its file is
-- gone, or made for another size of text, or the colorscheme changed its color.
function M.keep(buf, near)
  if colors[buf] and (colors[buf] ~= math_color() or epochs[buf] ~= store.epoch) then return true end
  for _, image in ipairs(used[buf] or {}) do
    if store.gone(image[1]) then return true end
    if image[1].state == "ready" and not store.sent(unpack(image)) then store.show(unpack(image)) end
  end
  for row in pairs(far[buf] or {}) do
    if near(row) then return true end
  end
  return false
end

vim.api.nvim_create_autocmd("BufWipeout", {
  group = vim.api.nvim_create_augroup("notedown.pieces", { clear = true }),
  callback = function(ev) used[ev.buf], far[ev.buf], colors[ev.buf], epochs[ev.buf] = nil, nil, nil, nil end,
})

return M
