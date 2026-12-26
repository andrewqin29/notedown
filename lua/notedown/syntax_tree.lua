-- The syntax trees of notes whose blocks are indented (autoindent.lua). Markdown takes a line
-- that's indented by 4 as code, so the spaces that were added have to be kept from its parser.

local blocks = require("notedown.blocks")

local M = {}

-- Whether any spaces were added.
local function has_pad(scan)
  if scan.padded == nil then
    scan.padded = false
    for _, pad in pairs(scan.pad) do
      if pad > 0 then scan.padded = true break end
    end
  end
  return scan.padded
end

-- Where spaces were added, the syntax tree for drawing is that of a hidden buffer with scan.lines, whose columns are
-- those of the marks. Returns that buffer, or the note's own if there are none.
local flats = {}

function M.flat(buf)
  local scan = blocks.scan(buf)
  if not has_pad(scan) then return buf end
  if not (flats[buf] and vim.api.nvim_buf_is_valid(flats[buf])) then
    flats[buf] = vim.api.nvim_create_buf(false, true)
    vim.bo[flats[buf]].undolevels = -1
    -- It isn't shown, so only the text of paragraphs needs trees of its own, and not what's in them.
    vim.treesitter.get_parser(flats[buf], "notedown", { error = false, injections = {
      notedown = '([(inline) (pipe_table_cell)] @injection.content (#set! injection.language "notedown_inline"))',
      notedown_inline = "",
    } })
  end
  blocks.update(flats[buf], scan.lines)
  return flats[buf]
end

-- And the tree that Neovim highlights the note with leaves those spaces out. Called before
-- it's parsed.
local PARTS = 30 -- the least in a tree, except the last
local parts = {} -- by buffer, the change that it was last set for
local waiting = {} -- buffers whose parser is busy

-- Neovim parses in steps, and between them the parser isn't done. If its parts were changed then,
-- the next step would parse the wrong one, and the start of the note would show as plain text.
-- So try again soon, and return true.
local function busy(buf, parser)
  if not next(parser._ranges_being_parsed or {}) then return false end
  if not waiting[buf] then
    waiting[buf] = true
    vim.defer_fn(function()
      waiting[buf] = nil
      if vim.api.nvim_buf_is_loaded(buf) then M.set_parts(buf) end
    end, 5)
  end
  return true
end

function M.set_parts(buf)
  local scan = blocks.scan(buf)
  if parts[buf] == scan.tick or not parts[buf] and not has_pad(scan) then return end
  local parser = vim.treesitter.get_parser(buf, "notedown", { error = false })
  if not parser or busy(buf, parser) then return end
  -- If the last of the spaces were removed, this makes one tree of the whole note.
  parts[buf] = scan.tick
  -- Neovim goes through all of a tree's parts for each line it draws. So make a new tree now
  -- and then, at a tag or heading after a blank line, where markdown starts over.
  local trees, list, from, offset = {}, {}, { 0, 0, 0 }, 0
  local comment = false
  local function cut(row, resume)
    if offset > from[3] then list[#list + 1] = { from[1], from[2], from[3], row, 0, offset } end
    from = { row, resume, offset + resume }
  end
  for i, line in ipairs(scan.raw) do
    local row, pad = i - 1, scan.pad[i - 1]
    local fresh = #list >= PARTS and not comment and scan.raw[i - 1] == "" and line:find("^[>#][># ]")
      and not scan.fenced[row] and not (scan.block[row] and scan.block[row - 1])
    if pad > 0 or fresh then cut(row, pad) end
    if fresh then trees[#trees + 1], list = list, {} end
    -- The plain find first, since the pattern is slow on a line without one.
    local opens = line:find("<!--", 1, true) and line:match(".*()<!%-%-")
    if opens or comment then comment = not line:find("-->", opens or 1, true) end
    offset = offset + #line + 1
  end
  cut(#scan.raw, 0)
  trees[#trees + 1] = list
  local before = parser:included_regions()
  local new = #before ~= #trees
  parser:set_included_regions(trees)
  -- Neovim only parses the trees on the screen, and at the next change it forgets the others.
  -- Then they'd all be new here, and be made again. Parsing any line makes the whole tree.
  for i, tree in ipairs(trees) do
    if (new or not before[i]) and tree[1] then parser:parse({ tree[1][1], tree[1][1] + 1 }) end
  end
end

vim.api.nvim_create_autocmd("BufUnload", {
  group = vim.api.nvim_create_augroup("notedown.syntax_tree", { clear = true }),
  callback = function(ev)
    local flat = flats[ev.buf]
    parts[ev.buf], flats[ev.buf] = nil, nil
    if flat then
      vim.schedule(function()
        if vim.api.nvim_buf_is_valid(flat) then vim.api.nvim_buf_delete(flat, { force = true }) end
      end)
    end
  end,
})

return M
