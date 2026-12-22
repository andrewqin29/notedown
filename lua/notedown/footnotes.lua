-- Footnotes. A reference is [^label] in the text, the label any string
-- without spaces or brackets; its definition is a line "[^label]: text" in the
-- section at the end of the note, which notedown keeps:
--
--   Bits are just bits[^bits], in any context[^ctx].
--
--   [^bits]: The smallest unit of information.
--   [^ctx]: What the program reads them as.
--
-- Footnotes are numbered by where each label is first referenced: each
-- reference shows as its number in superscript (¹ ²), and the section, in a
-- dim grey under a short rule, as "1. text". A label referenced more than once
-- is one footnote. On the cursor's line, both show as typed.
--
-- After each edit (on leaving insert mode, or a normal-mode change) the section
-- is brought up to date: a stub "[^label]: " added for each new label, and
-- definitions put in the order of first reference (the blank lines above them
-- kept, however many; at least one). Text you wrote is never deleted: a
-- definition no longer referenced goes last, and one whose label has another
-- before it after that, both shown by their label instead of a number. Ones
-- without text are deleted. A definition anywhere else in the note is moved into
-- the section. The update is part of the edit that caused it, so one u undoes
-- both; and none is made after an undo, as it would leave nothing to redo.
--
-- Indented lines right after a definition are more of its text.
--
-- Not in code (fenced, inline or >> blocks) or $math$, or after a \ ("\[^0-9]"), and
-- a reference in a definition's own text doesn't count.

local M = {}

local REF = "()%[%^([^%]%s]+)%]()"
local DEF = "^%[%^([^%]%s]+)%]:%s?(.*)$"

local SUPERSCRIPT = { "⁰", "¹", "²", "³", "⁴", "⁵", "⁶", "⁷", "⁸", "⁹" }
local function superscript(n)
  return (tostring(n):gsub("%d", function(d) return SUPERSCRIPT[tonumber(d) + 1] end))
end

M.superscript = superscript

-- Byte ranges (1-based, inclusive) of `code` in a line.
local function code_spans(line)
  local ranges = {}
  for from, to in line:gmatch("()`+.-`+()") do ranges[#ranges + 1] = { from, to - 1 } end
  return ranges
end

-- The note's footnotes, from a scan (blocks.lua):
--
--   refs     each reference as { row, col, end_col, label }, cols from 0
--   defs     each definition as { row, last, label, text, extra }: its rows, the text
--            on the first, and whether its label has another that counts
--   escaped  each \ before what would be a reference, as { row, col }
--   number   label to its number, by first reference
--   order    labels by number
--   section  first row of the definitions and blank lines ending the note
local cache = setmetatable({}, { __mode = "k" }) -- by scan, made again after a change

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
            -- (code or math)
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
  -- The one that counts is the first with text in it.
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

-- Whether there's text in a definition.
function M.written(def) return def.last > def.row or def.text:find("%S") ~= nil end

-- Bring the section up to date (see the top of this file).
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

  -- What the note should end with, from the first definition or blank line
  -- of its end: the blank lines there before any definition (at least one
  -- above definitions), then the definitions.
  local first = notes.section
  local old_tail = vim.list_slice(lines, first + 1, #lines)
  local gap = 0
  while old_tail[gap + 1] == "" do gap = gap + 1 end
  if #section > 0 then gap = math.max(gap, 1) end
  local tail = {}
  for i = 1, gap do tail[i] = "" end
  vim.list_extend(tail, section)

  -- Definitions elsewhere, to delete (from the bottom, so rows stay right).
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

-- Called by render.lua on every render.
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
    -- A short rule over the blank line above the section.
    local above = def.row - 1
    if not ruled and def.row >= notes.section and above >= 0 and scan.lines[above + 1] == "" then
      ruled = true
      add(above, 0, false, { virt_text = { { ("─"):rep(20), "NotedownFootnote" } }, virt_text_pos = "overlay" })
    end
  end
end

-- Keep the buffer's section up to date (init.lua, for each note).
function M.attach(buf)
  vim.api.nvim_create_autocmd({ "InsertLeave", "TextChanged" }, {
    group = vim.api.nvim_create_augroup("notedown.footnotes." .. buf, { clear = true }),
    buffer = buf,
    callback = function() M.sync(buf) end,
  })
end

return M
