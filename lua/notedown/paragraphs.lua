-- Wraps paragraphs and list items that contain $math$.
--
-- Neovim wraps by the typed text, and math is much longer typed than shown, so lines
-- would end too early. We wrap such lines ourselves, justify the paragraphs
-- (justify.lua), and show the result in place of the hidden line (hidden.lua).
--
-- The cursor's line shows as typed. Neovim still wraps lines that contain a picture, or
-- that have no visible line next to them to attach to.

local blocks = require("notedown.blocks")
local hidden = require("notedown.hidden")
local justify = require("notedown.justify")
local pieces = require("notedown.pieces")
local theorems = require("notedown.theorems")
local terminal = require("notedown.images.terminal")

local M = {}

-- Line starts that the rest of the text is indented past, such as bullets.
local PREFIXES = { "^%s*[-*+]%s+%[[x-]%]%s", "^%s*%d+[.)]%s+", "^%s*%[[x-]%]%s", "^%s*[-*+]%s+", "^%s*" }

-- Finds the lines to draw. Returns groups of adjacent lines, { first, last, before,
-- after } (before and after as in hidden.lua), and the math in each row, in the form
-- pieces.lua uses.
function M.find(buf, scan, columns, again)
  local formulas, other = {}, {}
  for _, item in ipairs(require("notedown.images.find").items(buf)) do
    local row = item.first
    if item.source.kind == "inline" and item.first == item.last then
      formulas[row] = formulas[row] or {}
      table.insert(formulas[row], { item.col + 1, item.end_col, item.source.text })
    else
      for r = item.first, item.last do other[r] = true end
    end
  end
  -- References like @lagrange also show as something other than what's typed.
  for _, link in ipairs(require("notedown.links").list(buf, scan)) do
    if link.theorem then formulas[link.row] = formulas[link.row] or {} end
  end
  local groups, rows = {}, {}
  if next(formulas) == nil or columns < 20 or not terminal.supported(again) then return groups, rows end

  local _, in_table = require("notedown.tables").find(scan)
  local function wraps(row)
    local line = scan.lines[row + 1]
    if not formulas[row] or other[row] or in_table[row] or scan.box[row] or line:find("^%s*[#>]") then return false end
    -- 4 is a margin for list indents and for hidden text, which Neovim still counts.
    return vim.api.nvim_strwidth(line) + 4 >= columns - (scan.indent[row] or 0)
  end
  local row = 0
  while row < #scan.lines do
    if wraps(row) then
      local group = { first = row, last = row }
      while wraps(group.last + 1) do group.last = group.last + 1 end
      group.before, group.after = hidden.beside(buf, scan, group.first, group.last)
      if group.before or group.after then
        groups[#groups + 1] = group
        for r = group.first, group.last do rows[r] = formulas[r] end
      end
      row = group.last
    end
    row = row + 1
  end
  return groups, rows
end

-- Splits pieces into words, each { w (its width), gap (spaces after it), space (their
-- highlight), pieces }. A word wider than `fit` is cut.
local function words(list, fit)
  local out, word = {}, nil
  local function put(text, groups, width, image)
    if word and word.w > 0 and word.w + width > fit then
      out[#out + 1], word = word, nil
    end
    word = word or { w = 0, gap = 0, space = {}, pieces = {} }
    local last = word.pieces[#word.pieces]
    if last and not image and not last.image and last[2] == groups then
      last[1] = last[1] .. text
    else
      table.insert(word.pieces, { text, groups, image = image })
    end
    word.w = word.w + width
  end
  for _, piece in ipairs(list) do
    if piece.image then
      put(piece[1], piece[2], piece[3], true)
    else
      for _, char in ipairs(vim.fn.split(piece[1], [[\zs]])) do
        if char ~= " " then
          put(char, piece[2], vim.api.nvim_strwidth(char))
        else
          if word then out[#out + 1], word = word, nil end
          local last = out[#out]
          if last then last.gap, last.space = last.gap + 1, piece[2] end
        end
      end
    end
  end
  out[#out + 1] = word
  return out
end

-- Wraps pieces (pieces.lua) to the given width. Returns lines of { pieces, width }.
function M.lines(list, columns)
  local out = {}
  for n, line in ipairs(justify.break_lines(words(list, columns), columns, true)) do
    local shown, width = {}, 0
    for k, word in ipairs(line) do
      vim.list_extend(shown, word.pieces)
      width = width + word.w
      if k < #line and word.gap > 0 then
        shown[#shown + 1] = { (" "):rep(word.gap), word.space }
        width = width + word.gap
      end
    end
    out[n] = { shown, width }
  end
  return out
end

-- Wraps a line as it's shown. `skip` is the number of bytes to leave out at its start
-- (blocks.lua).
local function wrap(line, skip, columns, marks, formulas, picture)
  local start = 0
  for _, pattern in ipairs(PREFIXES) do
    local _, last = line:find(pattern)
    if last then
      start = last
      break
    end
  end
  local prefix, hang = pieces.render(line, skip + 1, start, marks, {}, picture)
  local text = pieces.render(line, start + 1, #line, marks, formulas, picture)
  local plain = start == skip
  -- One column short of the window, like other paragraphs.
  local fit = math.max(1, columns - hang - 1)
  local out = {}
  local even = require("notedown.config").get("justify")
  local lines = justify.break_lines(words(text, fit), fit, not plain)
  for n, list in ipairs(lines) do
    local shown = n == 1 and vim.tbl_map(pieces.chunk, prefix) or { { (" "):rep(hang) } }
    local extra = plain and even and justify.stretch(list, fit) or {}
    for k, word in ipairs(list) do
      for _, piece in ipairs(word.pieces) do shown[#shown + 1] = pieces.chunk(piece) end
      if k < #list and word.gap > 0 then
        shown[#shown + 1] = pieces.chunk({ (" "):rep(word.gap + (extra[k] or 0)), word.space })
      end
    end
    out[n] = shown
  end
  return out
end

-- A cache key of everything that affects how a line shows, except its math images.
local function key(line, columns, marks)
  local parts = { columns, line, tostring(require("notedown.config").get("justify")) }
  for _, mark in ipairs(marks) do
    local opts = mark.opts
    vim.list_extend(parts, { mark.col, opts.end_col or "", tostring(mark.typed), opts.hl_group or "", opts.virt_text_pos or "" })
    for _, piece in ipairs(opts.virt_text or {}) do vim.list_extend(parts, { piece[1], piece[2] or "" }) end
  end
  return table.concat(parts, "\n")
end

-- Adds the marks for render.lua. `groups` and `formulas` are from M.find, and `view` is
-- described there. Returns the group being typed in, if any, as in tables.lua.
function M.marks(view, groups, formulas)
  local buf, scan, columns, editing = view.buf, view.scan, view.columns, view.editing
  local unfinished
  local ends = #groups > 0 and theorems.ends(buf, scan) or {}
  for _, group in ipairs(groups) do
    local typing = editing and editing >= group.first and editing <= group.last
    if typing then unfinished = group end
    local at = { first = group.first, last = group.last, before = group.before, after = group.after, hidden = {},
      lines = {}, ends = {} }
    for row = group.first, group.last do
      local indent, line = scan.indent[row] or 0, scan.lines[row + 1]
      local picture = typing and function() end or pieces.pictures(view, row, columns - indent)
      local marks = view.by_row[row] or {}
      local shown = pieces.remembered(buf, key((scan.skip[row] or 0) .. " " .. line, columns - indent, marks), function()
        local complete = true
        local lines = wrap(line, scan.skip[row] or 0, columns - indent, marks, formulas[row], function(tex)
          local piece = picture(tex)
          complete = complete and piece ~= nil
          return piece
        end)
        return lines, complete
      end)
      if ends[row] then shown = theorems.finish(shown, columns - indent) end
      at.hidden[row], at.ends[row] = true, #line
      at.lines[row] = pieces.in_callouts(blocks.callouts(scan, row), indent, shown)
    end
    hidden.add(at, view.add)
  end
  return unfinished
end

return M
