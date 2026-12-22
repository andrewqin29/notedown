-- The images in a note, in order, each:
--
--   source        what to make it from (convert.lua)
--   type          "math", "chart", "video", "picture" or "heading"
--   first, last   its rows, from 0
--   col, end_col  the byte its text starts at in the first, and ends at in
--                 the last
--   block         for a >> block
--   title         a theorem's block, whose first line it is
--   cell          for math in a table, which tables.lua draws: here only for what's
--                 wrong with it
--   caption       a picture's
--   key           the same for the same image after a change to the note
--
-- >> latex, >> tikz, >> mermaid and >> video blocks (blocks.lua), # and ## headings
-- (headings.lua), and, by markdown's parser, ![pictures](...) and inline
-- $math$ (pieces.lua says what is): not in code or on a block's >> and << lines. ```math, $$...$$ and
-- ```mermaid aren't part of the format (queries.lua). Worked out again only
-- after a change.

local pieces = require("notedown.pieces")

local M = {}

-- Directories a picture is looked for in, beside the note's own and nvim's.
local PICTURE_DIRS = { "img", "images", "assets", "static", "public", "media", "attachments" }

-- The file or URL a picture's or video's address means: a file is looked for from nvim's
-- directory and the note's, and in PICTURE_DIRS in each.
local function resolve(buf, address)
  if address:find("^data:") then return address end
  address = address:gsub("|.*", ""):gsub("^<", ""):gsub(">$", "")
  if address:find("^file://") then return vim.uri_to_fname(address) end
  if address:find("^%w%w+://") then return address end
  address = vim.uri_decode(address)
  if address:find("^[/~]") then return vim.fs.normalize(address) end
  for _, root in ipairs({ vim.fs.dirname(vim.api.nvim_buf_get_name(buf)), vim.uv.cwd() }) do
    for _, dir in ipairs({ root, unpack(vim.tbl_map(function(d) return root .. "/" .. d end, PICTURE_DIRS)) }) do
      local path = dir .. "/" .. address
      if vim.fn.filereadable(path) == 1 then return vim.fs.normalize(path) end
    end
  end
  return vim.fs.normalize(address)
end

-- Environments that are formulas of their own, or text: not for in one, as aligned, cases
-- and array are.
local DISPLAYS = {}
for name in ("equation align gather multline flalign alignat eqnarray displaymath math tabular center itemize enumerate"):gmatch("%S+") do
  DISPLAYS[name] = true
end

-- A >> latex block's lines as one display: each line its own centered formula, but for
-- those from a \begin to its \end, which are one. A display of its own among them (align,
-- gather, ...) is typeset as it is, between them. A \\ at the end of a formula is the
-- line break there is anyway, and a % comment ends with its line, not with the next one's.
local function display(lines)
  local formulas, depth = {}, 0
  for _, line in ipairs(lines) do
    local tex = line:gsub("\\\\", "\1"):gsub("\\%%", "\2"):gsub("%%.*$", ""):gsub("\2", "\\%%"):gsub("\1", "\\\\")
    tex = vim.trim(tex)
    if tex ~= "" then
      if depth > 0 then
        formulas[#formulas] = formulas[#formulas] .. "\n" .. tex
      else
        formulas[#formulas + 1] = tex
      end
      depth = math.max(0, depth + select(2, tex:gsub("\\begin%s*{", "")) - select(2, tex:gsub("\\end%s*{", "")))
    end
  end
  local out, group = {}, {}
  local function finish()
    if #group == 0 then return end
    -- (\\[2pt] stays, but for the last)
    for i, tex in ipairs(group) do
      local start, space = tex:match("^(.-)%s*\\\\(%[[^%]]*%])$")
      if not start then start = tex:match("^(.-)%s*\\\\%*?$") end
      group[i] = (start or tex) .. (i < #group and " \\\\" .. (space or "") or "")
    end
    out[#out + 1] = "\\begin{gather*}\n" .. table.concat(group, "\n") .. "\n\\end{gather*}"
    group = {}
  end
  for _, tex in ipairs(formulas) do
    if DISPLAYS[tex:match("^\\begin%s*{(%a+)%*?}")] then
      finish()
      out[#out + 1] = tex
    elseif not tex:find("^\\\\%*?$") then
      group[#group + 1] = tex
    end
  end
  finish()
  return #out > 0 and table.concat(out, "\n") or nil
end

-- A >> tikz block's lines as a drawing: the commands of a tikzpicture, or as it
-- is if it already has a \begin{tikzpicture}, \begin{tikzcd} or the like.
local function drawing(lines)
  local text = table.concat(lines, "\n")
  if not text:find("%S") then return nil end
  -- (a blank line ends a paragraph, an error in some of TikZ's commands)
  text = text:gsub("\n%s*\n", "\n%%\n")
  if text:find("\\begin{tikz") then return text end
  return "\\begin{tikzpicture}\n" .. text .. "\n\\end{tikzpicture}"
end

-- A >> video block: the file on its first line that isn't blank, and after the
-- tag, whether it plays by itself, again when it ends, and without its sound
-- (">> video auto loop mute").
local function video(buf, scan, block, add)
  local address
  for row = block.first + 1, block.last - 1 do
    address = address or vim.trim(scan.lines[row + 1]):match("^.+$")
  end
  if not address or address:find("^%w%w+://") then return end
  local words = {}
  for word in block.title:lower():gmatch("%S+") do words[word] = true end
  add({
    source = { kind = "video", path = resolve(buf, address), auto = words.auto == true,
      loop = words.loop == true, sound = not words.mute },
    type = "video",
    first = block.first,
    last = block.last,
    col = 0,
    end_col = #scan.lines[block.last + 1],
    block = true,
  }, address)
end

-- A >> title or >> subtitle block, or nil if it's blank: its lines as they show, and
-- the subtitles in it, the same, in order (parts); all its text; and what tells it
-- from others (id).
local function banner(scan, block)
  local plain = require("notedown.headings").plain
  local inner = {}
  for _, subtitle in ipairs(block.inner or {}) do inner[subtitle.first] = subtitle end
  local parts, text, ids = {}, {}, {}
  local row = block.first + 1
  while row < block.last do
    local line, subtitle = scan.lines[row + 1], inner[row]
    if subtitle then
      local part = banner(scan, subtitle)
      if part then parts[#parts + 1], text[#text + 1], ids[#ids + 1] = part, part.text, part.id end
      row = subtitle.last
    elseif line:find("%S") then
      local shown = plain(vim.trim(line))
      parts[#parts + 1], text[#text + 1], ids[#ids + 1] = shown, shown, shown
    end
    row = row + 1
  end
  if #parts == 0 then return nil end
  local kind = block.kind
  return { kind = "banner", scale = kind.banner, boxed = kind.boxed, parts = parts, text = table.concat(text, "\n"),
    id = ("%s%s\n%s\n<<"):format(kind.banner, kind.boxed and " boxed" or "", table.concat(ids, "\n")) }
end

local function blocks(buf, scan, add)
  for _, block in ipairs(scan.blocks) do
    local kind = block.kind
    if kind.video then video(buf, scan, block, add) end
    local source = kind.banner and not block.within and banner(scan, block)
    if source then
      add({
        source = source,
        type = "math",
        first = block.first,
        last = block.last,
        col = 0,
        end_col = #scan.lines[block.last + 1],
        block = true,
      }, source.id)
    end
    if kind.math or kind.chart then
      local lines = vim.list_slice(scan.lines, block.first + 2, block.last)
      local text
      if kind.math then
        text = display(lines)
      elseif kind.chart == "tikz" then
        text = drawing(lines)
      elseif #lines > 0 then
        text = table.concat(lines, "\n")
      end
      if text then
        add({
          source = { kind = kind.math and "latex" or kind.chart, text = text },
          type = kind.math and "math" or "chart",
          first = block.first,
          last = block.last,
          col = 0,
          end_col = #scan.lines[block.last + 1],
          block = true,
        }, text)
      end
    end
  end
end

local function headings(buf, scan, add)
  local notes = require("notedown.footnotes").read(scan)
  local refs = {}
  for _, ref in ipairs(notes.refs) do
    refs[ref.row] = refs[ref.row] or {}
    table.insert(refs[ref.row], 1, ref)
  end
  for _, heading in ipairs(require("notedown.headings").list(buf)) do
    if heading.level <= 2 and heading.text ~= "" then
      -- (its footnotes as their numbers)
      local line = scan.lines[heading.row + 1]
      for _, ref in ipairs(refs[heading.row] or {}) do
        line = line:sub(1, ref.col) .. require("notedown.footnotes").superscript(notes.number[ref.label]) .. line:sub(ref.end_col + 1)
      end
      add({
        source = { kind = "heading", text = require("notedown.headings").marked(vim.trim(line:gsub("^#+%s+", ""))), level = heading.level },
        type = "heading",
        first = heading.row,
        last = heading.row,
        col = 0,
        end_col = #scan.lines[heading.row + 1],
      }, heading.level .. heading.text)
    end
  end
end

-- A theorem's first line (theorems.lua), as wide as the text.
local function titles(buf, scan, add)
  local width = require("notedown.blocks").BAR_WIDTH
  for _, block in ipairs(require("notedown.theorems").list(buf, scan)) do
    local number = block.number and "(" .. block.number .. ")" or ""
    add({
      source = { kind = "title", tag = block.tag, text = block.rest, number = number, size = block.kind.size, color = block.kind.fg,
        bars = width * (#block.parents + 1) },
      type = "heading",
      title = block,
      first = block.first,
      last = block.first,
      col = 0,
      end_col = #scan.lines[block.first + 1],
    }, number .. block.tag .. " " .. block.rest)
  end
end

-- An Obsidian link, ![[picture.png]], too.
local inline_query
local INLINE_QUERY = [[
  (image [
    (link_destination) @address
    (image_description (shortcut_link (link_text) @address))
  ]) @picture
]]

-- What $s are only text in, and brackets.
local OPAQUE = { code_span = true, image = true, link_destination = true, link_title = true, uri_autolink = true,
  html_tag = true }

local function pictures(buf, scan, add, in_table)
  local function picture(row, col, last, end_col, address)
    -- (code; and tables.lua draws what's in cells)
    if scan.verbatim[row] or scan.fenced[row] or in_table[row] then return end
    local alt = vim.trim(scan.lines[row + 1]:sub(col + 1):match("^!%[(.-)%]") or "")
    add({ first = row, last = last, col = col, end_col = end_col, type = "picture",
      source = { kind = "picture", path = resolve(buf, address) }, caption = alt ~= "" and alt or nil }, address)
  end
  for _, root in ipairs(require("notedown.inline").with(buf, scan, { "![" })) do
    inline_query = inline_query or vim.treesitter.query.parse("notedown_inline", INLINE_QUERY)
    local starts = {}
    for _, match in inline_query:iter_matches(root, buf) do
      local found = {}
      for id, nodes in pairs(match) do found[inline_query.captures[id]] = nodes[1] end
      local first, col, last, end_col = found.picture:range()
      starts[first .. " " .. col] = true
      picture(first, col, last, end_col, vim.treesitter.get_node_text(found.address, buf))
    end
    -- One whose path has spaces isn't a picture to the parser, as with links (links.lua).
    local first, _, last = root:range()
    for row = first, last do
      for from, address, to in (scan.lines[row + 1] or ""):gmatch("()!%[[^%[%]]*%]%(([^()]*)%)()") do
        local node = root:named_descendant_for_range(row, from, row, from + 1)
        while node and node:type() ~= "code_span" do node = node:parent() end
        if not node and address:find("%S%s+%S") and address:find("%.%w+$") and not starts[row .. " " .. from - 1] then
          picture(row, from - 1, row, to - 1, vim.trim(address))
        end
      end
    end
  end
end

local function math_in_text(buf, scan, add, in_table)
  for _, root in ipairs(require("notedown.inline").with(buf, scan, { "$" })) do
    local top, left, bottom, right = root:range()
    local lines = vim.list_slice(scan.lines, top + 1, math.min(bottom + 1, #scan.lines))
    if bottom - top + 1 == #lines then lines[#lines] = lines[#lines]:sub(1, right) end
    lines[1] = lines[1]:sub(left + 1)
    local text = table.concat(lines, "\n")
    local function place(offset)
      local before = text:sub(1, offset)
      local _, rows = before:gsub("\n", "")
      return top + rows, rows == 0 and left + offset or #before:match("[^\n]*$")
    end
    local function opaque(row, col)
      local node = root:named_descendant_for_range(row, col, row, col + 1)
      while node and not OPAQUE[node:type()] do node = node:parent() end
      return node ~= nil
    end
    for _, span in ipairs(pieces.math(text)) do
      local first, col = place(span[1] - 1)
      local last, end_col = place(span[2])
      local line = scan.lines[first + 1]
      -- (a heading is an image itself, its math in it)
      if not (scan.verbatim[first] or scan.fenced[first] or opaque(first, col)
        or not scan.block[first] and line:find("^ ? ? ?##?%s")) then
        local tex = vim.trim(span[3]:gsub("^`", ""):gsub("`$", ""))
        local in_text = first == last and (line:sub(1, col) .. line:sub(end_col + 1)):find("%S")
        local level = line:match("^ ? ? ?(####?#?#?)%s")
        local cell = in_table[first] ~= nil
        add({ first = first, last = last, col = col, end_col = end_col, type = "math", cell = cell,
          source = (in_text or cell) and { kind = "inline", text = tex, color = level and "NotedownH" .. #level or nil }
            or { kind = "latex", text = "\\[" .. tex .. "\\]" } }, text:sub(span[1], span[2]))
      end
    end
  end
end

local cache = {} -- by buffer: { tick, items, rows }

function M.items(buf)
  local tick = vim.api.nvim_buf_get_changedtick(buf)
  if cache[buf] and cache[buf].tick == tick then return cache[buf].items end

  local scan = require("notedown.blocks").scan(buf)
  local items = {}
  local function add(item, text)
    item.key = item.type .. "\n" .. text
    items[#items + 1] = item
  end
  blocks(buf, scan, add)
  headings(buf, scan, add)
  titles(buf, scan, add)
  local _, in_table = require("notedown.tables").find(scan)
  pictures(buf, scan, add, in_table)
  math_in_text(buf, scan, add, in_table)
  table.sort(items, function(a, b)
    if a.first ~= b.first then return a.first < b.first end
    return a.col < b.col
  end)
  -- The same image twice in a note: told apart by their order.
  local seen = {}
  for _, item in ipairs(items) do
    local nth = (seen[item.key] or 0) + 1
    seen[item.key] = nth
    item.key = nth .. "\n" .. item.key
  end
  local rows = {}
  for _, item in ipairs(items) do
    if item.source.kind ~= "inline" and not item.title then
      for row = item.first, item.last do rows[row] = true end
    end
  end
  cache[buf] = { tick = tick, items = items, rows = rows }
  return items
end

-- The rows with an image that isn't math in a line of text, or a theorem's title,
-- whose line always shows.
function M.rows(buf)
  M.items(buf)
  return cache[buf].rows
end

vim.api.nvim_create_autocmd("BufWipeout", {
  group = vim.api.nvim_create_augroup("notedown.images.find", { clear = true }),
  callback = function(ev) cache[ev.buf] = nil end,
})

return M
