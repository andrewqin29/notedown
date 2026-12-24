-- Footnotes:
--
--   Bits are just bits[^bits], in any context[^ctx].
--
--   [^bits]: The smallest unit of information.
--   [^ctx]: What the program reads them as.
--
-- Footnotes are numbered in the order they're first referenced. A reference shows as a
-- superscript number, and a definition as "1. text". Indented lines after a definition
-- belong to it. Code, $math$ and \[^x] don't count as references, and neither do
-- references inside definitions.
--
-- We keep the definitions in a section at the end of the note. After every edit:
--
--   - A new label gets an empty definition, "[^label]: ".
--   - Definitions are sorted by number, and ones elsewhere in the note are moved here.
--   - Definitions without a reference go after those, and duplicates last. They show
--     their label instead of a number.
--   - Empty definitions that aren't referenced are deleted. Written text never is.
--
-- The update joins the edit's undo step, so a single u reverts both. After an undo we
-- don't update, because that would make redo impossible.

local M = {}

local REF = "()%[%^([^%]%s]+)%]()"
local DEF = "^%[%^([^%]%s]+)%]:%s?(.*)$"

local SUPERSCRIPT = { "⁰", "¹", "²", "³", "⁴", "⁵", "⁶", "⁷", "⁸", "⁹" }
local function superscript(n)
  return (tostring(n):gsub("%d", function(d) return SUPERSCRIPT[tonumber(d) + 1] end))
end

M.superscript = superscript

-- The byte ranges (from 1, inclusive) of `code` in a line.
local function code_spans(line)
  local ranges = {}
  for from, to in line:gmatch("()`+.-`+()") do ranges[#ranges + 1] = { from, to - 1 } end
  return ranges
end

-- Reads the note's footnotes from a scan (blocks.lua). Rows and columns start from 0.
--
--   refs     references: { row, col, end_col, label }
--   defs     definitions: { row, last (row), label, text (of the first row),
--            extra (true for a duplicate) }
--   escaped  each \ before a [^label], as { row, col }
--   number   the number for each label
--   order    the label for each number
--   section  the row where the section at the end starts, with the blank lines above it
local cache = setmetatable({}, { __mode = "k" }) -- keyed by scan; a change to the note makes a new one

function M.read(scan)
  if cache[scan] then return cache[scan] end
  local lines = scan.lines
  local out = { refs = {}, defs = {}, escaped = {}, number = {}, order = {} }
  cache[scan] = out
  local function text_row(row) return not scan.fenced[row] and not scan.verbatim[row] end
  local by_label, defined = {}, {}
  local open
  for i, line in ipairs(lines) do
    local row = i - 1
    local label, text = line:match(DEF)
    if not text_row(row) then
      open = nil
    elseif label then
      open = { row = row, last = row, label = label, text = text }
      out.defs[#out.defs + 1] = open
      defined[row] = true
      by_label[label] = by_label[label] or {}
      table.insert(by_label[label], open)
    elseif open and line:find("^%s+%S") and not scan.block[row] then
      open.last, defined[row] = row, true
    else
      open = nil
      if line:find("[^", 1, true) then
        local spans = code_spans(line)
        for _, span in ipairs(require("notedown.pieces").math(line)) do spans[#spans + 1] = span end
        for from, label_, to in line:gmatch(REF) do
          local inside = false
          for _, span in ipairs(spans) do
            if from >= span[1] and from <= span[2] then inside = true end
          end
          if inside then
            -- In code or math, so not a reference.
          elseif line:sub(from - 1, from - 1) == "\\" then
            out.escaped[#out.escaped + 1] = { row = row, col = from - 2 }
          else
            out.refs[#out.refs + 1] = { row = row, col = from - 1, end_col = to - 1, label = label_ }
            if not out.number[label_] then
              out.order[#out.order + 1] = label_
              out.number[label_] = #out.order
            end
          end
        end
      end
    end
  end
  -- If a label is defined twice, use the first definition that has text.
  for _, defs in pairs(by_label) do
    local counts = defs[1]
    for _, def in ipairs(defs) do
      if M.written(def) then
        counts = def
        break
      end
    end
    for _, def in ipairs(defs) do def.extra = def ~= counts end
  end
  out.section = #lines
  while out.section > 0 and (lines[out.section] == "" or defined[out.section - 1]) do out.section = out.section - 1 end
  return out
end

-- Whether a definition has any text.
function M.written(def) return def.last > def.row or def.text:find("%S") ~= nil end

-- Updates the section at the end, as described at the top of this file.
function M.sync(buf)
  if not vim.api.nvim_buf_is_valid(buf) or not vim.bo[buf].modifiable then return end
  local scan = require("notedown.blocks").scan(buf)
  local notes = M.read(scan)
  if #notes.refs == 0 and #notes.defs == 0 then return end

  local lines = scan.lines
  local section, counts = {}, {}
  local function put(def)
    section[#section + 1] = "[^" .. def.label .. "]: " .. def.text
    vim.list_extend(section, lines, def.row + 2, def.last + 1)
  end
  for _, def in ipairs(notes.defs) do
    if not def.extra then counts[def.label] = def end
  end
  for _, label in ipairs(notes.order) do put(counts[label] or { label = label, text = "", row = 0, last = 0 }) end
  for _, extra in ipairs({ false, true }) do
    for _, def in ipairs(notes.defs) do
      if def.extra == extra and (extra or not notes.number[def.label]) and M.written(def) then put(def) end
    end
  end

  -- What the note should end with: the blank lines that are there now (at least one, if
  -- there are definitions), then the definitions.
  local first = notes.section
  local old_tail = vim.list_slice(lines, first + 1, #lines)
  local gap = 0
  while old_tail[gap + 1] == "" do gap = gap + 1 end
  if #section > 0 then gap = math.max(gap, 1) end
  local tail = {}
  for i = 1, gap do tail[i] = "" end
  vim.list_extend(tail, section)

  -- Definitions elsewhere, to delete. Last one first, so that the rows of the others
  -- stay valid.
  local elsewhere = {}
  for _, def in ipairs(notes.defs) do
    if def.row < first then table.insert(elsewhere, 1, def) end
  end
  if #elsewhere == 0 and vim.deep_equal(tail, old_tail) then return end
  local undo = vim.fn.undotree(buf)
  if undo.seq_cur < undo.seq_last then return end

  pcall(vim.cmd.undojoin)
  vim.api.nvim_buf_set_lines(buf, first, -1, false, tail)
  for _, def in ipairs(elsewhere) do
    vim.api.nvim_buf_set_lines(buf, def.row, def.last + 1, false, {})
  end
end

-- Adds the marks for render.lua.
function M.marks(scan, add)
  local notes = M.read(scan)
  for _, ref in ipairs(notes.refs) do
    add(ref.row, ref.col, true, {
      end_col = ref.end_col,
      conceal = "",
      virt_text = { { superscript(notes.number[ref.label]), "NotedownFootnoteRef" } },
      virt_text_pos = "inline",
    })
  end
  for _, slash in ipairs(notes.escaped) do add(slash.row, slash.col, true, { end_col = slash.col + 1, conceal = "" }) end
  local ruled = false
  for _, def in ipairs(notes.defs) do
    local line = scan.lines[def.row + 1]
    local number = not def.extra and notes.number[def.label]
    local marker = #line - #def.text
    add(def.row, 0, true, {
      end_col = marker,
      conceal = "",
      virt_text = { { number and (number .. ". ") or ("[" .. def.label .. "] "), "NotedownFootnote" } },
      virt_text_pos = "inline",
    })
    if #line > marker then
      add(def.row, marker, false, { end_col = #line, hl_group = "NotedownFootnote", priority = 200 })
    end
    for row = def.row + 1, def.last do
      add(row, 0, false, { end_col = #scan.lines[row + 1], hl_group = "NotedownFootnote", priority = 200 })
    end
    -- A short line above the section.
    local above = def.row - 1
    if not ruled and def.row >= notes.section and above >= 0 and scan.lines[above + 1] == "" then
      ruled = true
      add(above, 0, false, { virt_text = { { ("─"):rep(20), "NotedownFootnote" } }, virt_text_pos = "overlay" })
    end
  end
end

-- Updates the section after each edit in the buffer. Also before saving, since a command
-- that edits and saves, such as :s/a/b/ | w, saves before TextChanged.
function M.attach(buf)
  vim.api.nvim_create_autocmd({ "InsertLeave", "TextChanged", "BufWritePre" }, {
    group = vim.api.nvim_create_augroup("notedown.footnotes." .. buf, { clear = true }),
    buffer = buf,
    callback = function()
      if not vim.fn.mode():find("^[iR]") then M.sync(buf) end
    end,
  })
end

return M
