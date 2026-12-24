-- Finds the images in a note, in order. Each has:
--
--   source        what to make it from (convert.lua)
--   type          "math", "chart", "video", "picture" or "heading"
--   first, last   its rows, from 0
--   col, end_col  where its text starts in the first row and ends in the last, in bytes
--   block         true for a >> block
--   title         the theorem block, if it's the first line of one
--   cell          true for math in a table, which tables.lua draws. Only here for errors.
--   caption       a picture's caption
--   key           identifies the image, even after other parts of the note change
--
-- Images come from >> blocks (blocks.lua), # and ## headings (headings.lua), theorem
-- titles (theorems.lua), ![pictures](...), and $math$ (pieces.lua). Code is skipped, as
-- are >> and << lines. ```math, $$...$$ and ```mermaid aren't part of the format
-- (queries.lua). The result is cached until the note changes.

local pieces = require("notedown.pieces")

local M = {}

-- Folders to look for pictures in, inside the note's folder and Neovim's current one.
local PICTURE_DIRS = { "img", "images", "assets", "static", "public", "media", "attachments" }

-- The file or URL for a picture's or video's address. Looks in the note's folder and
-- Neovim's current one, and in the PICTURE_DIRS of each.
local function resolve(buf, address)
  if address:find("^data:") then return address end
  address = address:gsub("|.*", ""):gsub("^<", ""):gsub(">$", "")
  if address:find("^file://") then return vim.uri_to_fname(address) end
  if address:find("^%w%w+://") then return address end
  address = vim.uri_decode(address)
  if address:find("^[/~]") then return vim.fs.normalize(address) end
  for _, root in ipairs({ require("notedown.window").folder(buf), vim.uv.cwd() }) do
    for _, dir in ipairs({ root, unpack(vim.tbl_map(function(d) return root .. "/" .. d end, PICTURE_DIRS)) }) do
      local path = dir .. "/" .. address
      if vim.fn.filereadable(path) == 1 then return vim.fs.normalize(path) end
    end
  end
  return vim.fs.normalize(address)
end

-- Environments that are a formula of their own, or text. Others, like aligned or cases,
-- can only be used inside a formula.
local DISPLAYS = {}
for name in ("equation align gather multline flalign alignat eqnarray displaymath math tabular center itemize enumerate"):gmatch("%S+") do
  DISPLAYS[name] = true
end

-- Turns the lines of a >> latex block into LaTeX. Each line is a centered formula, and
-- so is everything from a \begin to its \end. Environments in DISPLAYS are used as they
-- are. A \\ at the end of a line isn't needed, and a % comment ends with its line.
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
    -- Keep a \\[2pt], except after the last one.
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

-- Turns the lines of a >> tikz block into a drawing. Adds the tikzpicture environment,
-- unless there's already one, such as tikzcd.
local function drawing(lines)
  local text = table.concat(lines, "\n")
  if not text:find("%S") then return nil end
  -- A blank line ends a paragraph, which is an error in some TikZ commands.
  text = text:gsub("\n%s*\n", "\n%%\n")
  if text:find("\\begin{tikz") then return text end
  return "\\begin{tikzpicture}\n" .. text .. "\n\\end{tikzpicture}"
end

-- Adds a >> video block. Its first line with text is the file. After the tag there can
-- be auto (play by itself), loop, and mute.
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

-- Reads a >> title or >> subtitle block, or returns nil if it's empty: its lines and
-- subtitles in order (parts), all of its text, and an id that depends on its content.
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
      local lines = require("notedown.blocks").inside(scan, block)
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
      -- Show footnotes as their numbers.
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

-- Adds the first line of each theorem (theorems.lua), which is as wide as the text.
local function titles(buf, scan, add)
  local width = require("notedown.blocks").BAR_WIDTH
  for _, block in ipairs(require("notedown.theorems").list(buf, scan)) do
    local number = block.number and "(" .. block.number .. ")" or ""
    add({
      source = { kind = "title", tag = block.tag, text = block.rest, number = number, size = block.kind.size, color = block.kind.fg,
        bars = width + block.at },
      type = "heading",
      title = block,
      first = block.first,
      last = block.first,
      col = 0,
      end_col = #scan.lines[block.first + 1],
    }, number .. block.tag .. " " .. block.rest)
  end
end

-- Also finds Obsidian's ![[picture.png]].
local inline_query
local INLINE_QUERY = [[
  (image [
    (link_destination) @address
    (image_description (shortcut_link (link_text) @address))
  ]) @picture
]]

-- Inside these, $ is just text, and so are brackets.
local OPAQUE = { code_span = true, image = true, link_destination = true, link_title = true, uri_autolink = true,
  html_tag = true }

local function pictures(buf, scan, add, in_table)
  local function picture(row, col, last, end_col, address)
    -- Skip code, and tables, which tables.lua draws.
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
    -- Markdown's parser doesn't find pictures with spaces in their path (see
    -- links.lua).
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
    -- The row and column of an offset in the text. Each has to be past the one before, so
    -- that the line breaks are only gone through once.
    local row, start, newline = top, 0, text:find("\n", 1, true)
    local function place(offset)
      while newline and newline <= offset do
        row, start = row + 1, newline
        newline = text:find("\n", start + 1, true)
      end
      return row, offset - start + (row == top and left or 0)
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
      -- Skip headings, which are images themselves, including their math.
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

local cache = {} -- by buffer: { tick, place, items, rows }

-- Where the files of pictures are looked for, which can change without the text.
function M.place(buf) return require("notedown.window").folder(buf) .. "\n" .. (vim.uv.cwd() or "") end

function M.items(buf)
  local tick, place = vim.api.nvim_buf_get_changedtick(buf), M.place(buf)
  if cache[buf] and cache[buf].tick == tick and cache[buf].place == place then return cache[buf].items end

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
  -- If the same image is in the note twice, their order tells them apart.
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
  cache[buf] = { tick = tick, place = place, items = items, rows = rows }
  return items
end

-- The rows that have an image, except for math inside text and theorem titles, whose
-- lines are always visible.
function M.rows(buf)
  M.items(buf)
  return cache[buf].rows
end

vim.api.nvim_create_autocmd("BufUnload", {
  group = vim.api.nvim_create_augroup("notedown.images.find", { clear = true }),
  callback = function(ev) cache[ev.buf] = nil end,
})

return M
