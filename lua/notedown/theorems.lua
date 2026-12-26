-- Theorem blocks. blocks.lua finds them, block_marks.lua draws them, and this file numbers them.
--
--   >> theorem Lagrange
--   If $H \leq G$ then $|H|$ divides $|G|$.
--   <<
--   >> proof
--   The cosets of $H$ partition $G$.
--   <<
--
-- Theorems, lemmas, corollaries, propositions and definitions share one count, which
-- restarts in each ## section. The number comes from the heading: under "## 3.2 Cosets"
-- they are 3.2.1, 3.2.2, and so on. Before the first section of "# 3. Quotients" they
-- are 3.0.1, 3.0.2, and without numbered headings 1, 2. Examples, problems and
-- proofs have no number. A problem's name shows after it: "Problem: Dog".
--
-- @lagrange links to the theorem and shows as "Theorem 3.2.1". The label is the
-- theorem's name in lowercase with dashes, or one given at the end of the first line:
-- ">> theorem First isomorphism theorem @iso". @3.2.1 works too, but doesn't follow the
-- theorem if its number changes.
--
-- Formulas with a label are numbered too, by a count of their own: ">> latex @energy" has
-- (3.2.1) at the right, and @energy shows as that.
--
-- A block that starts on the line right after another's << is joined to it, and they
-- show as one block.

local M = {}

local END = "□"
M.END = END

-- Turns a name into a label. Links to headings use the same rule (links.lua).
function M.slug(text)
  -- One at a time, because a pattern set would match single bytes of these characters.
  text = vim.fn.tolower(vim.trim(text)) -- string.lower only knows ASCII
  for from, to in pairs({ ["‘"] = "", ["’"] = "", ["“"] = "", ["”"] = "", ["–"] = "-", ["—"] = "-" }) do
    text = text:gsub(from, to)
  end
  return (text:gsub("[^%w%s\128-\255-]", ""):gsub("%s+", "-"))
end

-- The number at the start of a heading: "3.2" in "3.2 Lagrange", "3" in "3. Quotients".
local function typed_number(text)
  local number = text:match("^(%d[%d.]*)%s") or text:match("^(%d[%d.]*)$")
  number = number and number:gsub("%.+$", "")
  return number and #number:match("^%d+") <= 3 and number or nil
end

local equations = setmetatable({}, { __mode = "k" }) -- the same as cache, for M.equations
local cache = setmetatable({}, { __mode = "k" }) -- keyed by scan (blocks.lua); a change to the note makes a new scan

-- The note's theorem blocks in order. Adds these fields to each: name, number and
-- label, if it has them; tag and rest, the two parts of its title; joined and followed,
-- whether it's joined to the block before and after it.
function M.list(buf, scan)
  if cache[scan] then return cache[scan] end
  local list, all_blocks = {}, {}
  cache[scan], equations[scan] = list, {}
  for _, block in ipairs(scan.blocks) do
    local label = block.kind.math and block.title:match("%f[@]@([%w_\128-\255][%w_\128-\255-]*)%s*$")
    if label then block.label = vim.fn.tolower(label) end
    if block.kind.theorem or label then all_blocks[#all_blocks + 1] = block end
  end
  if #all_blocks == 0 then return list end
  table.sort(all_blocks, function(a, b) return a.first < b.first end)

  local headings = require("notedown.headings")
  local all, at, chapter, section = headings.list(buf), 1, nil, nil
  local given = vim.b[buf].notedown_numbers -- for a part of a note (preview.lua)
  local counts, ends = { theorem = {}, math = {} }, {}
  for _, block in ipairs(all_blocks) do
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
    if kind.numbered or kind.math then
      local within = section or chapter and chapter .. ".0" or ""
      local count = kind.math and counts.math or counts.theorem
      count[within] = (count[within] or 0) + 1
      block.number = given and table.remove(given, 1) or (within ~= "" and within .. "." or "") .. count[within]
    end
    list[#list + 1] = kind.theorem and block or nil
    if kind.math then table.insert(equations[scan], block) end
    block.rest = ""
    if kind.numbered then
      local name, label = block.title:match("^(.-)%s*%f[@]@([%w_-]+)$")
      name = vim.trim(name or block.title)
      if name ~= "" then
        block.name = headings.plain(name)
        block.rest = block.name .. ":"
        label = label or M.slug(name)
      end
      block.label = label and vim.fn.tolower(label)
    elseif kind.named and block.title ~= "" then
      block.name = headings.plain(block.title)
      block.rest = block.name
    end
    if kind.theorem then
      block.tag = kind.theorem .. ((kind.named or block.rest == "") and ":" or "")
      local before = ends[block.first - 1]
      if before and #before.parents == #block.parents then before.followed, block.joined = true, true end
      ends[block.last] = block
    end
  end
  return list
end

-- The note's numbered formulas in order, with their number and label.
function M.equations(buf, scan)
  M.list(buf, scan)
  return equations[scan]
end

local by_label = setmetatable({}, { __mode = "k" }) -- also keyed by scan

-- The first theorem or formula with this label, or theorem with this number.
function M.find(buf, scan, label)
  local found = by_label[scan]
  if not found then
    found = {}
    by_label[scan] = found
    for _, block in ipairs(M.list(buf, scan)) do
      for _, name in ipairs({ block.label or block.number, block.number }) do found[name] = found[name] or block end
    end
    for _, block in ipairs(M.equations(buf, scan)) do found[block.label] = found[block.label] or block end
  end
  return found[vim.fn.tolower(label)]
end

-- The text shown for a reference to the block.
function M.reference(block)
  if block.kind.math then return "(" .. block.number .. ")" end
  return block.kind.theorem .. " " .. block.number
end

-- The references in a line, each { from, to (exclusive), block }, in bytes from 1.
-- Words that aren't a label, and email addresses, don't count. The words are the second value,
-- as { from, to, label }.
function M.references(buf, scan, line)
  local list, unknown = {}, {}
  for from, word in line:gmatch("()@([%w_\128-\255][%w\128-\255._-]*)") do
    if not line:sub(1, from - 1):find("[%w@/\\._-]$") then
      local number, name = word:match("^%d+[%d.]*%f[^%d]"), word:match("^[^.]*")
      -- Try names before numbers, for "1st-law". Also without what follows a dash or quote.
      local labels = name:find("%D") and { name, name:match("^(.-)%-%-") or name:match("^[%w_-]+") } or {}
      -- Not the 1 of "1abc", which is a name that isn't there.
      if number and not word:find("^[%a_\128-\255]", #number + 1) then labels[#labels + 1] = number end
      local count = #list
      for _, label in ipairs(labels) do
        local block = M.find(buf, scan, label)
        if block then
          list[#list + 1] = { from, from + 1 + #label, block }
          break
        end
      end
      local label = labels[#labels]
      if #list == count and label then unknown[#unknown + 1] = { from, from + 1 + #label, label } end
    end
  end
  return list, unknown
end

-- The rows where a proof's □ goes: its last line, if that shows as text.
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

-- Adds □ to the right end of some virtual lines, or on a new line if it doesn't fit.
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

-- Adds the marks for render.lua: the blank line between joined blocks, and □. in_group
-- has the rows that paragraphs.lua draws, including their □.
function M.marks(buf, scan, add, columns, in_group)
  local blocks, pieces = require("notedown.blocks"), require("notedown.pieces")
  local list = M.list(buf, scan)
  if #list == 0 then return end
  local ends = M.ends(buf, scan)
  -- Adds a virtual line at the end of the block, above the next line of the note.
  local function after(block, line, when)
    local callouts = vim.list_extend(vim.list_slice(block.parents), { block })
    local indent = block.at + blocks.BAR_WIDTH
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
      -- If the next block is folded, block_marks.lua adds this line.
      after(block, function() return {} end, function(closed_at) return not closed_at(block.last + 1) end)
    end
  end
end

return M
