-- Works out how a piece of text shows, so that it can be drawn as virtual text by
-- tables.lua and paragraphs.lua. The result is a list of pieces { text, groups
-- (highlights), width, image (true for math) }.

local layout = require("notedown.images.layout")
local store = require("notedown.images.store")
local terminal = require("notedown.images.terminal")

local M = {}

local PICTURE = "\u{f03e} "
local CODE = "@markup.raw.notedown_inline"

-- Finds the $math$ in a text, as { from, to, tex }, in bytes from 1. To leave prices
-- like "$5 or $6" alone, there can't be a space just inside the $s or a digit after
-- them. An escaped \$, a $ in `code` and a double $$ don't count either.
function M.math(text)
  local list, start = {}, 1
  if not text:find("$", 1, true) then return list end
  -- Blank out `code`, but keep $`x`$, which is math.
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
      start = to + 1 -- a price
    else
      list[#list + 1] = { from, to, vim.trim(text:sub(from + 1, to - 1)) }
      start = to + 1
    end
  end
end

-- What Neovim's markdown parser finds in a text: { from, to, group, conceal }, in bytes
-- from 1.
local parsed = require("notedown.memo")(function(text)
  local out = {}
  local ok, query = pcall(vim.treesitter.query.get, "notedown_inline", "highlights")
  if not ok or not query then return out end
  local root = vim.treesitter.get_string_parser(text, "notedown_inline"):parse()[1]:root()
  for id, node, metadata in query:iter_captures(root, text) do
    local name = query.captures[id]
    -- With the metadata, since a query can hide just a part of the node.
    local _, _, from, _, _, to = unpack(vim.treesitter.get_range(node, text, metadata[id]))
    local conceal = metadata.conceal or metadata[id] and metadata[id].conceal
    local colors = not name:find("^_") and name ~= "spell" and name ~= "nospell" and name ~= "conceal"
    out[#out + 1] = { from + 1, to, colors and "@" .. name .. ".notedown_inline" or nil, conceal }
  end
  return out
end)

-- Turns bytes `from` to `to` of a line into pieces. Also returns their total width.
--
--   marks    the marks that other parts of notedown put on the line
--   spans    the math in the line, from M.math
--   picture  returns the piece for some math, or nil to show it as typed
--   group    optional, a highlight for all of the text
function M.render(line, from, to, marks, spans, picture, group)
  local text = line:sub(from, to)
  -- For each byte: its highlights, whether it's hidden, the pieces shown instead of it,
  -- and the pieces shown before it.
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
        -- Pad with spaces if it's shorter than the text it covers.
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

-- Converts a piece to a chunk of virtual text.
function M.chunk(piece) return { piece[1], #piece[2] > 0 and piece[2] or nil } end

-- Gives a line of virtual text the colors of the callout it's in, if any.
function M.on_tint(kind, line)
  if not kind then return line end
  return vim.tbl_map(function(chunk)
    if not chunk[2] then return { chunk[1], kind.text } end
    if type(chunk[2]) ~= "table" or not vim.list_contains(chunk[2], CODE) then return chunk end
    return { chunk[1], vim.list_extend(vim.list_slice(chunk[2]), { kind.shade }) }
  end, line)
end

-- Puts the callouts' bars in front of virtual lines.
function M.in_callouts(callouts, indent, lines)
  if #callouts == 0 then return lines end
  return vim.tbl_map(function(line)
    line = M.on_tint(callouts[#callouts].kind, line)
    return layout.in_callouts(callouts, vim.list_extend({ { (" "):rep(indent) } }, line))
  end, lines)
end

-- State of each buffer's math:
--
--   used    images shown: { image, width, height, stands_in (for one not made yet) }
--   far     rows with math that isn't made yet, because they're far from the window
--   colors  the color the math was drawn in
--   epochs  store.lua's epoch when it was drawn
local used, far, colors, epochs = {}, {}, {}, {}

local function math_color() return require("notedown.highlights").get("NotedownMath").fg or 0 end

-- Resets that state. Called before the buffer is drawn again.
function M.start(buf) used[buf], far[buf], colors[buf], epochs[buf] = {}, {}, math_color(), store.epoch end

-- Returns a function that gives the piece for some math on this row. It returns nil
-- while the image is being made, and `again` is called when it's ready. If the row
-- isn't `near` the window, only images that already exist are used.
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

-- Caches fn() by key, cell size and math color, so that unchanged lines aren't worked
-- out again. Not cached until all the math in it is ready. Emptied at LIMIT results.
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

-- Called on every draw. Resends images the terminal has dropped. Returns true if the
-- buffer has to be drawn again, because its math changed color or size, lost its file,
-- or is near the window but not made yet.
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
