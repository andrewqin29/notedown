-- Exports a note to Markdown, for :export to a path that ends in .md or .qmd.
--
--   .md    GitHub's Markdown, which most programs read. Theorems are quotes with their number,
--          and references to them are links.
--   .qmd   Quarto's. Theorems, formulas and citations use its own syntax, so it numbers them
--          itself, and their numbers can be different.
--
-- TikZ drawings are saved as SVGs in a folder next to the file, named like it. Line breaks are kept,
-- as notes show them.

local markdown = require("notedown.markdown")
local theorems = require("notedown.theorems")

local M = {}

-- Quarto's names for theorems, in front of their labels.
local PREFIX = { Theorem = "thm", Lemma = "lem", Corollary = "cor", Proposition = "prp", Definition = "def", Example = "exm" }

-- Whether the line is a horizontal line: ---, *** or ___.
local function is_rule(line)
  local bare = line:gsub("%s", "")
  return bare:find("^%-%-%-+$") ~= nil or bare:find("^%*%*%*+$") ~= nil or bare:find("^___+$") ~= nil
end

local Doc = {}
Doc.__index = Doc

-- A path from the exported file's folder, if it's in it, or else the whole path.
function Doc:path(path)
  if path:find("^%w%w+:") then return path end
  local inside = vim.fs.relpath(self.folder, path)
  return ((inside or path):gsub("[ ()]", function(char) return ("%%%02X"):format(char:byte()) end))
end

-- Text for an attribute or a quoted title.
local function attribute(text) return (text:gsub("&", "&amp;"):gsub('"', "&quot;"):gsub("<", "&lt;")) end

local function id_of(block)
  if block.label then return block.label end
  return (block.number or "r" .. block.first):gsub("%.", "-")
end

function Doc:quarto_id(block)
  return (block.kind.math and "eq" or PREFIX[block.kind.theorem]) .. "-" .. id_of(block)
end

-- What a link of links.lua is in Markdown, or nil to leave it as typed.
function Doc:link(link)
  if link.theorem then
    local block = link.theorem
    if self.quarto then return "@" .. self:quarto_id(block) end
    return ("[%s](#%s)"):format(theorems.reference(block), id_of(block))
  elseif link.source then
    return self.quarto and "[@" .. link.source.key .. "]" or ("[[%d]](#source-%d)"):format(link.number, link.number)
  elseif link.other then
    return ("%s (%s)"):format(link.other.reference, vim.fn.fnamemodify(link.other.path, ":t:r"))
  end
end

-- A piece of a line with its styles changed to Markdown's. `row` is for its links, and
-- `offset` where the piece starts in the row.
function Doc:inline(text, row, offset)
  local kept = {}
  local function keep(part)
    kept[#kept + 1] = part
    return "\1" .. #kept .. "\1"
  end
  text = text:gsub("[\1-\3]", " ")
  -- Set aside what isn't text, from the end so that the positions stay right: links, then
  -- code and math.
  local parts = {}
  for _, link in ipairs(row and self.links[row] or {}) do
    local from, to = link.col - offset, link.end_col - offset
    if from >= 0 and to <= #text then
      local shown = self:link(link)
      if shown then
        parts[#parts + 1] = { from, to, shown }
      elseif link.text then
        -- Its text stays, for its styles. A link to another note goes to that one's Markdown.
        local address = link.address:gsub("%.nd%f[#%z]", "." .. self.extension):gsub(" ", "%%20")
        parts[#parts + 1] = { link.text[2] - offset, to, "](" .. address .. ")" }
        parts[#parts + 1] = { from, link.text[1] - offset, "[" }
      else
        parts[#parts + 1] = { from, to, text:sub(from + 1, to) }
      end
    end
  end
  table.sort(parts, function(a, b) return a[1] > b[1] end)
  for _, part in ipairs(parts) do text = text:sub(1, part[1]) .. keep(part[3]) .. text:sub(part[2] + 1) end
  text = text:gsub("(`+)(.-)%1", function(ticks, code) return keep(ticks .. code .. ticks) end):gsub("%b<>", function(tag) return tag:find("^</?%a") and keep(tag) or nil end)
  text = text:gsub("%[%^[^%]%s]+%]", keep)
  local spans = require("notedown.pieces").math(text)
  for i = #spans, 1, -1 do
    text = text:sub(1, spans[i][1] - 1) .. keep(text:sub(spans[i][1], spans[i][2])) .. text:sub(spans[i][2] + 1)
  end
  text = text:gsub("\\%p", keep):gsub("%$", "\\$")
  text = require("notedown.typography").smarten(text)

  local function style(ranges, length, before, after)
    for i = #ranges, 1, -1 do
      local from, to = ranges[i][1], ranges[i][2] -- `to` is just past the end
      text = text:sub(1, from - 1) .. keep(before) .. text:sub(from + length, to - length - 1) .. keep(after or before) .. text:sub(to)
    end
  end
  style(markdown.strikes(text), 2, "~~")
  style(markdown.underlines(text), 2, self.quarto and "[" or "<ins>", self.quarto and "]{.underline}" or "</ins>")
  style(markdown.highlights(text), 2, self.quarto and "[" or "<mark>", self.quarto and "]{.mark}" or "</mark>")
  style(markdown.emphasis(text, "_"), 1, "\2")
  style(markdown.emphasis(text, "*"), 1, "**")
  local count = 1
  while count > 0 do
    text, count = text:gsub("\1(%d+)\1", function(i) return kept[tonumber(i)] end)
  end
  return (text:gsub("\2", "*"))
end

-- Lines of LaTeX as a formula on its own.
function Doc:formula(tex, block)
  -- One line doesn't need the environment that centers several.
  local single = tex:match("^\\begin{gather%*}\n([^\n]*)\n\\end{gather%*}$")
  if single then tex = single end
  if block and block.number and not self.quarto then
    local tag = " \\tag{" .. block.number .. "}"
    if single or not tex:find("\\end{[^}]*}$") then tex = tex .. tag else tex = tex:gsub("%s*(\\end{[^}]*})$", function(ending) return tag .. "\n" .. ending end) end
  end
  -- In a list, GitHub doesn't see the $$.
  local fenced = block and block.indent > 0 and not self.quarto
  local lines = vim.split(fenced and "```math\n" .. tex .. "\n```" or "$$\n" .. tex .. "\n$$", "\n")
  if block and block.number then
    if self.quarto then
      lines[#lines] = "$$ {#" .. self:quarto_id(block) .. "}"
    else
      lines = vim.list_extend({ ('<a id="%s"></a>'):format(id_of(block)), "" }, lines)
    end
  end
  return lines
end

function Doc:picture(item, path)
  local caption = item.caption and self:inline(item.caption) or ""
  if self.quarto then
    local width = item.share and (" width=%d%%"):format(item.share * 100 + 0.5) or ""
    return { ("![%s](%s){fig-align=\"%s\"%s}"):format(caption, path, item.align or "center", width) }
  end
  if not item.share and (item.align or "center") == "center" and caption == "" then return { ("![](%s)"):format(path) } end
  local out = { ('<p align="%s"><img src="%s"%s></p>'):format(item.align or "center", attribute(path),
    item.share and (' width="%d%%"'):format(item.share * 100 + 0.5) or "") }
  -- Outside of HTML, since that has no styles and math.
  if caption ~= "" then vim.list_extend(out, { "", caption }) end
  return out
end

local function banner(source, out)
  for _, part in ipairs(source.parts) do
    if type(part) == "table" then banner(part, out) else out[#out + 1] = { part, source.scale } end
  end
  return out
end

-- The lines for a >> block, not indented.
function Doc:block(block)
  local kind, scan = block.kind, self.scan
  local item = self.items[block.first]
  local function inside()
    local out = self:flow(block.first + 1, block.last - 1, block.indent)
    while out[1] == "" do table.remove(out, 1) end
    while out[#out] == "" do out[#out] = nil end
    return out
  end
  local function quoted(lines)
    return vim.tbl_map(function(line) return line == "" and ">" or "> " .. line end, lines)
  end
  if kind.theorem then
    local name = block.name and self:inline(block.name)
    if self.quarto then
      local lines = kind.proof and { "::: {.proof}" } or { "::: {#" .. self:quarto_id(block) .. "}" }
      if name then vim.list_extend(lines, { "## " .. name, "" }) end
      return vim.list_extend(vim.list_extend(lines, inside()), { ":::" })
    end
    local head = kind.proof and "*Proof.*"
      or ("**%s%s%s.**"):format(kind.theorem, block.number and " " .. block.number or "", name and " (" .. name .. ")" or "")
    if block.number then head = ('<a id="%s"></a>'):format(id_of(block)) .. head end
    local lines = { head, "" }
    vim.list_extend(lines, inside())
    if kind.proof then
      local last = lines[#lines]
      -- Not after a formula, code or a quote.
      if last:find("^[%w\128-\255*(\"$\\]") and not last:find("^%$%$") then lines[#lines] = last .. " " .. theorems.END
      else vim.list_extend(lines, { "", theorems.END }) end
    end
    return quoted(lines)
  elseif kind.bg then
    local name = kind.name or kind.title:lower()
    local title = block.title ~= "" and self:inline(block.title) or nil
    if self.quarto then
      local lines = { ("::: {.callout-%s}"):format(name) }
      if title then vim.list_extend(lines, { "## " .. title, "" }) end
      return vim.list_extend(vim.list_extend(lines, inside()), { ":::" })
    end
    -- GitHub only has these outside of other blocks.
    local head = block.within or block.indent > 0 or #block.parents > 0
    local lines = head and { "**" .. (title or kind.title) .. "**", "" } or { "[!" .. name:upper() .. "]" }
    if title and not head then vim.list_extend(lines, { "**" .. title .. "**", "" }) end
    return quoted(vim.list_extend(lines, inside()))
  elseif kind.code then
    local lines = require("notedown.blocks").inside(scan, block)
    local fence = "```"
    for _, line in ipairs(lines) do
      local ticks = line:match("^%s*(```+)")
      if ticks and #ticks >= #fence then fence = ticks .. "`" end
    end
    local language = kind.output and "" or kind.name or kind.code
    return vim.list_extend(vim.list_extend({ fence .. language }, lines), { fence })
  elseif kind.box then
    local lines = {}
    for row = block.first + 1, block.last - 1 do lines[#lines + 1] = self:inline(scan.lines[row + 1]:gsub("^%s*#*%s*", ""), nil) .. "  " end
    return quoted(lines)
  elseif item and kind.banner then
    local lines = {}
    -- Quarto needs a blank line between them.
    for i, part in ipairs(banner(item.source, {})) do
      if self.quarto then
        vim.list_extend(lines, { ("::: {style=\"text-align: center; font-size: %.1fem; font-weight: bold\"}"):format(part[2]), part[1], ":::", "" })
      else
        lines[#lines + 1] = ('<h%d align="center">%s</h%d>'):format(i == 1 and 1 or 3, attribute(part[1]), i == 1 and 1 or 3)
      end
    end
    if lines[#lines] == "" then lines[#lines] = nil end
    return lines
  elseif item and kind.math then
    return self:formula(item.source.text, block)
  elseif item and kind.chart == "mermaid" then
    return vim.list_extend(vim.list_extend({ self.quarto and "```{mermaid}" or "```mermaid" }, vim.split(item.source.text, "\n")), { "```" })
  elseif item and kind.chart then
    local name = ("%s_files/drawing-%d.svg"):format(self.name, #self.drawings + 1)
    self.drawings[#self.drawings + 1] = { source = item.source, path = self.folder .. "/" .. name }
    return self:picture({}, self:path(self.folder .. "/" .. name))
  elseif item and kind.picture then
    return self:picture(item, self:path(item.source.path))
  elseif item and kind.video then
    local path = self:path(item.source.path)
    local lines = self.quarto and { "{{< video " .. path .. " >}}" }
      or { ('<video src="%s" controls%s></video>'):format(attribute(path), item.share and (' width="%d%%"'):format(item.share * 100 + 0.5) or "") }
    if item.caption then vim.list_extend(lines, { "", self:inline(item.caption) }) end
    return lines
  end
  -- Empty, or something we don't know.
  return vim.list_extend(vim.list_extend({ "```" }, vim.list_slice(scan.lines, block.first + 1, block.last + 1)), { "```" })
end

-- The rows as Markdown, without the first `indent` spaces.
function Doc:flow(first, last, indent)
  local scan, out = self.scan, {}
  local parse = require("notedown.lists").parse
  local function gap() if #out > 0 and out[#out] ~= "" then out[#out + 1] = "" end end
  local function text_at(row) return scan.lines[row + 1]:find("%S") and not self.blocks[row] and not scan.fenced[row] and not self.tables[row] end
  local row = first
  while row <= last do
    local line = scan.lines[row + 1]
    local block = self.blocks[row]
    if block and block.last <= last then
      -- Not one on the row before, as in a list, but a blank line apart, which Markdown needs.
      gap()
      local space = (" "):rep(math.max(0, block.indent - indent))
      for _, shown in ipairs(self:block(block)) do out[#out + 1] = shown == "" and "" or space .. shown end
      row = block.last + 1
      if row <= last then gap() end
    elseif scan.fenced[row] then
      out[#out + 1] = line:sub(indent + 1)
      row = row + 1
    else
      local spaces = #line:match("^ *")
      local from = math.min(spaces, indent)
      local prefix = line:sub(from + 1):match("^#+%s+") or line:sub(from + 1):match("^[%s>]+") or ""
      local item = parse(line)
      if item then
        prefix = line:sub(from + 1, item.start)
        if item.box then
          local lead = line:sub(from + 1, item.indent)
          prefix = lead .. (item.mark and item.mark:match("^%d+[.)]") or "-") .. " [" .. (item.box:sub(2, 2) == "x" and "x" or " ") .. "] "
        end
      end
      local start = item and item.start or from + #prefix
      local rest = line:sub(start + 1)
      if prefix:find("^#") then
        gap()
        rest = rest:gsub("%s+#+%s*$", "")
      elseif item and #out > 0 and row > first and text_at(row - 1) and not parse(scan.lines[row]) and indent == spaces then
        gap() -- a list right after a paragraph
      end
      -- Markdown would take the line after a quote or table as part of it.
      local above = row > first and scan.lines[row] or ""
      local quote = line:find("^%s*>") ~= nil
      if above:find("%S") and (self.tables[row] ~= self.tables[row - 1] or quote ~= (above:find("^%s*>") ~= nil)) then gap() end
      local shown = prefix .. (rest:find("%S") and not is_rule(line) and self:inline(rest, row, start) or rest)
      -- Notes keep line breaks.
      local following = row < last and scan.lines[row + 2]
      if shown:find("%S") and following and following:find("%S") and not prefix:find("^#") and not self.tables[row] and text_at(row + 1)
        and not parse(following) and quote == (following:find("^%s*>") ~= nil) and not following:find("^#+%s") and not is_rule(line) and not is_rule(following) then
        shown = shown .. "  "
      end
      if shown ~= "" or out[#out] ~= "" then out[#out + 1] = shown end
      if prefix:find("^#") and row < last then gap() end
      row = row + 1
    end
  end
  return out
end

-- The note as Markdown for a file at `path`. Returns its lines, and the drawings it
-- needs, each { source, path }.
function M.convert(buf, path)
  local scan = require("notedown.blocks").scan(buf)
  local links = require("notedown.links")
  local doc = setmetatable({ scan = scan, folder = vim.fs.dirname(path), name = vim.fn.fnamemodify(path, ":t:r"),
    extension = path:match("%.(%w+)$"), quarto = path:find("%.qmd$") ~= nil, links = {}, blocks = {}, items = {}, tables = {}, drawings = {} }, Doc)
  for _, link in ipairs(links.list(buf, scan)) do
    if link.row == link.end_row then
      doc.links[link.row] = doc.links[link.row] or {}
      table.insert(doc.links[link.row], link)
    end
  end
  theorems.list(buf, scan)
  for _, block in ipairs(scan.blocks) do
    if not block.within then doc.blocks[block.first] = block end
  end
  for _, item in ipairs(require("notedown.images.find").items(buf)) do
    if item.block then doc.items[item.first] = item end
  end
  for _, found in ipairs((require("notedown.tables").find(scan))) do
    for row = found.first, found.last do doc.tables[row] = found end
  end
  local lines = doc:flow(0, #scan.lines - 1, 0)
  local cited = links.cited(buf, scan)
  if #cited > 0 and doc.quarto then
    local sources = require("notedown.citations").sources(buf)
    lines = vim.list_extend({ "---", "bibliography: " .. vim.json.encode(doc:path(sources.path)), "---", "" }, lines)
  elseif #cited > 0 then
    vim.list_extend(lines, { "", "---", "" })
    for n, source in ipairs(cited) do
      local shown = require("notedown.citations").describe(source)
      lines[#lines + 1] = ('<a id="source-%d"></a>[%d] %s%s'):format(n, n, doc:inline(shown.text), shown.url and " <" .. shown.url .. ">" or "")
      lines[#lines + 1] = ""
    end
  end
  while lines[#lines] == "" do lines[#lines] = nil end
  return lines, doc.drawings
end

-- Saves the note at `path`. Calls done(problem, count) as export.lua's save does.
function M.save(buf, path, done)
  local ok, lines, drawings = pcall(M.convert, buf, path)
  if not ok then return done(tostring(lines)) end
  local wrong, left = 0, #drawings
  local dir = vim.fn.tempname()
  local function finish()
    vim.fn.delete(dir, "rf")
    local written, problem = pcall(vim.fn.writefile, lines, path)
    done(not written and "can't write " .. path .. ": " .. tostring(problem) or nil, wrong)
  end
  if left == 0 then return finish() end
  vim.fn.mkdir(dir, "p")
  vim.fn.mkdir(vim.fs.dirname(drawings[1].path), "p")
  local print
  for _, entry in ipairs(require("notedown.themes").list()) do
    if entry.id == "print" then print = entry.theme end
  end
  local function in_theme(fn) return require("notedown.highlights").with(print, fn) end
  for i, drawing in ipairs(drawings) do
    coroutine.wrap(function()
      local made, asset = pcall(require("notedown.export").make, drawing.source, dir .. "/a" .. i, false, false, in_theme)
      if made and asset.svg then
        vim.fn.writefile(vim.split(asset.svg, "\n"), drawing.path)
      else
        wrong = wrong + 1
      end
      left = left - 1
      if left == 0 then vim.schedule(finish) end
    end)()
  end
end

return M
