-- Theorem blocks (blocks.lua finds and draws them, as callouts without an icon):
--
--   >> theorem Lagrange
--   If $H \leq G$ then $|H|$ divides $|G|$.
--   <<
--   >> proof
--   The cosets of $H$ partition $G$.
--   <<
--
-- The first line shows as "Theorem Lagrange:", larger and bold (an image, like a
-- heading), Theorem in black on gray and the name underlined, with its number at the
-- right. lemma, corollary, proposition and
-- definition are the same, as large as the text; example and proof have no name or
-- number, and a proof ends with □.
--
-- They're numbered together within each ## section, by the numbers typed in the
-- headings: 3.2.1, 3.2.2, ... in "## 3.2 Lagrange's theorem", 3.0.1 before the
-- first section of "# 3. Quotients", and 1, 2, ... in a note without them.
--
-- @lagrange in the text shows as "Theorem 3.2.1", and is a link to it (links.lua).
-- The label is the name, in lowercase with dashes, or what the first line ends with:
-- ">> theorem First isomorphism theorem @iso". @3.2.1 is the same, by its number: it
-- stays that number when others are added before it.
--
-- One that starts on the line after another's << is joined to it: one block, with a
-- blank line between them.

local M = {}

local END = "□"
M.END = END

-- A name as a label, which is also how links name headings (links.lua).
function M.slug(text)
  -- (one at a time: a set would take them for bytes)
  text = vim.trim(text):lower()
  for from, to in pairs({ ["‘"] = "", ["’"] = "", ["“"] = "", ["”"] = "", ["–"] = "-", ["—"] = "-" }) do
    text = text:gsub(from, to)
  end
  return (text:gsub("[^%w%s\128-\255-]", ""):gsub("%s+", "-"))
end

-- The number a heading starts with: "3.2" for "3.2 Lagrange", "3" for "3. Quotients".
local function typed_number(text)
  local number = text:match("^(%d[%d.]*)%s") or text:match("^(%d[%d.]*)$")
  number = number and number:gsub("%.+$", "")
  return number and #number:match("^%d+") <= 3 and number or nil
end

local cache = setmetatable({}, { __mode = "k" }) -- by scan (blocks.lua), made again after a change

-- The note's theorem blocks, in order, each with these added: name, number and
-- label, if it has them; tag and rest, what its first line shows; and joined and followed,
-- whether it's joined to the one before it, and the one after it to it.
function M.list(buf, scan)
  if cache[scan] then return cache[scan] end
  local list = {}
  cache[scan] = list
  for _, block in ipairs(scan.blocks) do
    if block.kind.theorem then list[#list + 1] = block end
  end
  if #list == 0 then return list end
  table.sort(list, function(a, b) return a.first < b.first end)

  local headings = require("notedown.headings")
  local all, at, chapter, section = headings.list(buf), 1, nil, nil
  local counts, ends = {}, {}
  for _, block in ipairs(list) do
    while all[at] and all[at].row < block.first do
      local number = typed_number(all[at].text)
      if all[at].level == 1 then
        chapter, section = number, nil
      elseif all[at].level == 2 then
        section = number and chapter and not number:find(".", 1, true) and chapter .. "." .. number or number
      end
      at = at + 1
    end
    local kind = block.kind
    block.rest = ""
    if kind.numbered then
      local within = section or chapter and chapter .. ".0" or ""
      counts[within] = (counts[within] or 0) + 1
      block.number = (within ~= "" and within .. "." or "") .. counts[within]
      local name, label = block.title:match("^(.-)%s*%f[@]@([%w_-]+)$")
      name = vim.trim(name or block.title)
      if name ~= "" then
        block.name = headings.plain(name)
        block.rest = block.name .. ":"
        label = label or M.slug(name)
      end
      block.label = label and label:lower()
    end
    block.tag = kind.theorem .. (block.rest == "" and ":" or "")
    local before = ends[block.first - 1]
    if before and #before.parents == #block.parents then before.followed, block.joined = true, true end
    ends[block.last] = block
  end
  return list
end

-- The one with that label, the first if there are more, or number.
function M.find(buf, scan, label)
  label = label:lower()
  for _, block in ipairs(M.list(buf, scan)) do
    if block.label == label or block.number == label then return block end
  end
end

-- What a reference to it shows.
function M.reference(block) return block.kind.theorem .. " " .. block.number end

-- The references in a line, each { from, to, block }, bytes from 1, to the one after
-- its last. An @word that's no block's label isn't one, nor is what's in an email.
function M.references(buf, scan, line)
  local list = {}
  for from, word in line:gmatch("()@([%w\128-\255][%w\128-\255._-]*)") do
    if not line:sub(1, from - 1):find("[%w@/\\._-]$") then
      word = word:match("^%d+[%d.]*%f[^%d]") or word:match("^[^.]*")
      -- (a dash or a quote can come right after it)
      for _, label in ipairs({ word, word:match("^(.-)%-%-") or word:match("^[%w_-]+") }) do
        local block = M.find(buf, scan, label)
        if block then
          list[#list + 1] = { from, from + 1 + #label, block }
          break
        end
      end
    end
  end
  return list
end

-- By row, those a proof's □ goes on: its last, if its text shows there.
function M.ends(buf, scan)
  local rows = {}
  local images = require("notedown.images.find").rows(buf)
  local _, in_table = require("notedown.tables").find(scan)
  for _, block in ipairs(M.list(buf, scan)) do
    local row = block.last - 1
    if block.kind.proof and row > block.first and not (scan.verbatim[row] or images[row] or in_table[row]) then
      rows[row] = block
    end
  end
  return rows
end

-- A line of virtual text with a proof's □ at its end, a column short of the edge
-- like other text, or on a line of its own if there's no room.
function M.finish(lines, columns)
  local last, width = lines[#lines], 0
  for _, chunk in ipairs(last) do width = width + vim.api.nvim_strwidth(chunk[1]) end
  if width + 2 > columns then
    last, width = {}, 0
    lines = vim.list_extend(vim.list_slice(lines), { last })
  else
    last = vim.list_slice(last)
    lines = vim.list_extend(vim.list_slice(lines, 1, #lines - 1), { last })
  end
  last[#last + 1] = { (" "):rep(columns - width - 2) .. END .. " " }
  return lines
end

-- Called by render.lua on every render: blank lines between joined blocks, and
-- proofs' □. in_group has the rows paragraphs.lua draws, □ too.
function M.marks(buf, scan, add, columns, in_group)
  local blocks, pieces = require("notedown.blocks"), require("notedown.pieces")
  local list = M.list(buf, scan)
  if #list == 0 then return end
  local ends = M.ends(buf, scan)
  -- A line of the block's after it, over the next one.
  local function after(block, line, when)
    local callouts = vim.list_extend(vim.list_slice(block.parents), { block })
    local indent = blocks.BAR_WIDTH * #callouts
    if not scan.lines[block.last + 2] then return end
    add(block.last + 1, 0, false, {
      virt_lines = pieces.in_callouts(callouts, indent, { line(columns - indent) }),
      virt_lines_above = true,
    }, nil, when)
  end
  for _, block in ipairs(list) do
    local row = block.last - 1
    if block.kind.proof and row > block.first then
      if not ends[row] then
        after(block, function(width) return M.finish({ {} }, width)[1] end,
          function(closed_at) return not closed_at(block.last) end)
      elseif not in_group[row] then
        add(row, 0, "insert", { virt_text = { { END .. " ", block.kind.fg } }, virt_text_pos = "eol_right_align" })
      end
    end
    if block.followed then
      -- (blocks.lua has it if that one's folded)
      after(block, function() return {} end, function(closed_at) return not closed_at(block.last + 1) end)
    end
  end
end

return M
