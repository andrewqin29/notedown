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
-- $math$: not in code or on a block's >> and << lines. ```math, $$...$$ and
-- ```mermaid aren't part of the format (queries.lua). Worked out again only
-- after a change.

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
  address = vim.uri_decode((address:gsub("%+", " ")))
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
-- those from a \begin to its \end, which are one. A block that starts with a display of
-- its own (align, gather, ...) is typeset as it is.
local function display(lines)
  local body = {}
  for _, line in ipairs(lines) do
    local tex = vim.trim(line)
    if tex ~= "" then body[#body + 1] = tex end
  end
  if #body == 0 then return nil end
  if DISPLAYS[body[1]:match("^\\begin%s*{(%a+)%*?}")] then return table.concat(body, "\n") end
  local formulas, depth = {}, 0
  for _, tex in ipairs(body) do
    if depth > 0 then
      formulas[#formulas] = formulas[#formulas] .. "\n" .. tex
    else
      formulas[#formulas + 1] = tex
    end
    depth = math.max(0, depth + select(2, tex:gsub("\\begin%s*{", "")) - select(2, tex:gsub("\\end%s*{", "")))
  end
  return "\\begin{gather*}\n" .. table.concat(formulas, " \\\\\n") .. "\n\\end{gather*}"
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
  for _, heading in ipairs(require("notedown.headings").list(buf)) do
    if heading.level <= 2 and heading.text ~= "" then
      add({
        source = { kind = "heading", text = heading.text, level = heading.level },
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
  (latex_block) @math
]]

local function pictures_and_math(buf, scan, add)
  local _, in_table = require("notedown.tables").find(scan)
  for _, root in ipairs(require("notedown.inline").with(buf, scan, { "![", "$" })) do
    inline_query = inline_query or vim.treesitter.query.parse("notedown_inline", INLINE_QUERY)
    for _, match in inline_query:iter_matches(root, buf) do
      local found = {}
      for id, nodes in pairs(match) do found[inline_query.captures[id]] = nodes[1] end
      local first, col, last, end_col = (found.picture or found.math):range()
      local item = { first = first, last = last, col = col, end_col = end_col }
      if scan.verbatim[first] or scan.fenced[first] then
        -- (code)
      elseif in_table[first] and found.picture then
        -- (tables.lua draws what's in cells)
      elseif found.math and not scan.block[first] and scan.lines[first + 1]:find("^ ? ? ?##?%s") then
        -- (a heading is an image itself, its math in it)
      elseif found.picture then
        local address = vim.treesitter.get_node_text(found.address, buf)
        local alt = vim.trim(scan.lines[first + 1]:sub(col + 1):match("^!%[(.-)%]") or "")
        item.type = "picture"
        item.source = { kind = "picture", path = resolve(buf, address) }
        item.caption = alt ~= "" and alt or nil
        add(item, address)
      else
        local text = vim.treesitter.get_node_text(found.math, buf)
        -- (no space inside the $s, so "$5 or $6" isn't math)
        local tex = text:match("^%$([^$%s].*)%$$") or text:match("^%$([^$%s])%$$")
        if tex and not tex:find("%s$") then
          tex = vim.trim(tex:gsub("^`", ""):gsub("`$", ""))
          local line = scan.lines[first + 1]
          local in_text = first == last and (line:sub(1, col) .. line:sub(end_col + 1)):find("%S")
          item.type = "math"
          local level = line:match("^ ? ? ?(####?#?#?)%s")
          local color = level and "NotedownH" .. #level or nil
          item.cell = in_table[first] ~= nil
          item.source = (in_text or item.cell) and { kind = "inline", text = tex, color = color } or { kind = "latex", text = "\\[" .. tex .. "\\]" }
          add(item, text)
        end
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
  pictures_and_math(buf, scan, add)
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
