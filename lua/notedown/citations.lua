-- Citations. @knuth shows as [1] if the note's .bib file (BibTeX) has a source with that key,
-- and the note's sources are listed at its end, in the order they're first cited. Enter on
-- one goes to it in the file.
--
-- The file is the setting `bibliography`, "references.bib", in the note's folder or above it.
-- A theorem or formula with the same label comes first (theorems.lua).

local M = {}

-- LaTeX's accents, with their character in Neovim's digraphs (:help digraph-table).
local ACCENTS = { ["'"] = "'", ["`"] = "!", ["^"] = ">", ['"'] = ":", ["~"] = "?", ["="] = "-", ["."] = ".", u = "(", v = "<",
  H = '"', c = ",", k = ";", r = "0" }
local LETTERS = { ss = "ß", o = "ø", O = "Ø", l = "ł", L = "Ł", ae = "æ", AE = "Æ", oe = "œ", OE = "Œ", aa = "å", AA = "Å",
  i = "i", j = "j", TeX = "TeX", LaTeX = "LaTeX" }

local function accented(accent, letter)
  if accent == "r" and letter:lower() == "a" then return letter == "a" and "å" or "Å" end
  local char = vim.fn.digraph_get(letter .. ACCENTS[accent])
  return char ~= ACCENTS[accent] and char or letter
end

-- Turns a field's LaTeX into text. Leaves $math$ as it is.
function M.text(tex)
  local out = {}
  for before, math in (tex .. "$$"):gmatch("([^$]*)(%$[^$]*%$)") do
    -- An escaped $ would look like math, but it's rare in a title.
    before = before:gsub("\\([`'^\"~=.])%s*{?\\?(%a)}?", accented):gsub("\\([uvHckr])%s*{\\?(%a)}", accented)
      :gsub("\\([uvHckr])%s+(%a)", accented):gsub("\\(%a+)%s*", function(name) return LETTERS[name] or "" end)
      :gsub("\\([&%%_#])", "%1"):gsub("[{}]", ""):gsub("~", " "):gsub("%-%-%-", "—"):gsub("%-%-", "–"):gsub("``", "“"):gsub("''", "”"):gsub("`", "‘")
      :gsub("%*", "∗") -- which would be markdown
    out[#out + 1] = before
    if math ~= "$$" then out[#out + 1] = math end
  end
  return vim.trim((table.concat(out):gsub("%s+", " ")))
end

-- Addresses, where ~ and -- are only themselves.
local VERBATIM = { url = true, doi = true, eprint = true }

local function address(tex)
  return vim.trim((tex:gsub("\\([&%%_#~])", "%1"):gsub("[{}]", "")))
end

-- The text of a field with names. Spaces and commas in {World Health Organization} are kept
-- as \1 and \2, since that's one name. people() puts them back.
local function names(tex)
  return M.text((tex:gsub("%b{}", function(group)
    if group:find("[%s,]") then return (M.text(group):gsub("%s", "\1"):gsub(",", "\2")) end
  end)))
end

local function field(name, tex)
  if VERBATIM[name] then return address(tex) end
  return (name == "author" or name == "editor") and names(tex) or M.text(tex)
end

-- Reads a .bib file. Returns its sources in order, each { key, type, row (from 0), fields }.
-- A mistake in one only loses that one.
function M.parse(text)
  local list, strings = {}, {}
  for month in ("January February March April May June July August September October November December"):gmatch("%S+") do
    strings[month:sub(1, 3):lower()] = month
  end
  -- A value: "…", {…}, a number or a name, joined with #. Returns it and where it ends.
  local function value(at)
    local parts = {}
    while true do
      at = text:match("^%s*()", at)
      local first = text:sub(at, at)
      if first == "{" then
        local inside, after = text:match("^(%b{})()", at)
        if not inside then return nil end
        parts[#parts + 1], at = inside:sub(2, -2), after
      elseif first == '"' then
        local depth, to = 0, at + 1
        while true do
          local char = text:sub(to, to)
          if char == "" then return nil end
          if char == "\\" then to = to + 1 end
          if char == '"' and depth == 0 then break end
          depth = depth + (char == "{" and 1 or char == "}" and -1 or 0)
          to = to + 1
        end
        parts[#parts + 1], at = text:sub(at + 1, to - 1), to + 1
      else
        local word, after = text:match("^([^%s,#{}()\"]+)()", at)
        if not word then return nil end
        parts[#parts + 1], at = strings[word:lower()] or word, after
      end
      local more = text:match("^%s*#()", at)
      if not more then return table.concat(parts), at end
      at = more
    end
  end

  local at, row, counted = 1, 0, 1
  while true do
    local from, kind, after = text:match("()@%s*(%a+)%s*[{(]()", at)
    if not from then return list end
    at = after
    kind = kind:lower()
    if kind == "string" then
      local name, to = text:match("^%s*([^%s=]+)%s*=()", at)
      local got = name and value(to)
      if got then strings[name:lower()] = got end
    elseif kind == "comment" or kind == "preamble" then
      -- What's in it isn't a source.
      at = text:match("^%b{}()", after - 1) or text:match("^%b()()", after - 1) or after
    else
      local key, to = text:match("^%s*([^%s,{}]+)%s*,()", at)
      if key then
        row = row + select(2, text:sub(counted, from - 1):gsub("\n", ""))
        counted = from
        local source = { key = key, type = kind, row = row, fields = {} }
        list[#list + 1], at = source, to
        while true do
          local name, start = text:match("^[%s,]*([%w_-]+)%s*=()", at)
          if not name then break end
          local got, stop = value(start)
          if not got then break end
          name = name:lower()
          source.fields[name] = source.fields[name] or field(name, got)
          at = stop
        end
      end
    end
  end
end

-- "Knuth, Donald E. and Lang, Serge" as "D. E. Knuth and S. Lang".
local function people(text)
  local function whole(shown) return (shown:gsub("\1", " "):gsub("\2", ",")) end
  local list = {}
  for name in (text .. " and "):gmatch("(.-)%s+and%s+") do
    local last, first = name:match("^(.-),%s*(.*)$")
    if last and first:find(",") then
      local suffix, given = first:match("^(.-),%s*(.*)$")
      last, first = last .. " " .. suffix, given
    elseif not last then
      first, last = name:match("^(.*)%s+(%S+)$")
      local before, particle = (first or ""):match("^(.-)%s+(%l.*)$")
      if particle then first, last = before, particle .. " " .. last end
    end
    local initials = (first or ""):gsub("[^%s-]+", function(word) return vim.fn.strcharpart(word, 0, 1) .. "." end)
    if name == "others" then
      list[#list + 1] = "others"
    elseif name:find("%S") then
      list[#list + 1] = whole(vim.trim(initials .. " " .. (last or name)))
    end
  end
  if list[#list] == "others" then return table.concat(list, ", ", 1, #list - 1) .. " et al." end
  if #list < 3 then return table.concat(list, " and ") end
  return table.concat(list, ", ", 1, #list - 1) .. ", and " .. list[#list]
end

-- How a source is listed, as { text, url }: its text has $math$ and the *title*.
function M.describe(source)
  local f = source.fields
  local parts = {}
  local function put(text, around)
    if not text or text == "" then return end
    parts[#parts + 1] = (around or "") .. text .. (around or "")
  end
  local who = f.author or f.editor
  put(who and people(who) .. (not f.author and " (ed.)" or ""))
  put(f.title or source.key, "*")
  local journal = f.journal or f.journaltitle
  if journal then
    put(journal .. (f.volume and " " .. f.volume or "") .. (f.number and "(" .. f.number .. ")" or ""))
  else
    put(f.booktitle and "in " .. f.booktitle)
    put(f.series and f.series .. (f.volume and " " .. f.volume or ""))
    put(f.edition and f.edition .. (f.edition:find("^%d+$") and "" or " edition"))
  end
  put(f.publisher or f.school or f.institution)
  put(f.eprint and (f.archiveprefix or f.eprinttype or "arXiv") .. ":" .. f.eprint or not (journal or f.booktitle) and f.howpublished)
  put(f.year or (f.date or ""):match("^%d%d%d%d"))
  put(f.pages and (f.pages:find("[–,]") and "pp. " or "p. ") .. f.pages)
  local url = f.doi and "https://doi.org/" .. f.doi:gsub("^https?://[^/]*/", "") or f.url
    or f.eprint and (f.archiveprefix or f.eprinttype or "arxiv"):lower() == "arxiv" and "https://arxiv.org/abs/" .. f.eprint
  return { text = table.concat(parts, ", ") .. ".", url = url or nil }
end

-- The .bib file for the buffer's note, or nil.
local function find(buf)
  local name = require("notedown.config").get("bibliography")
  if name:find("^[/~]") then
    name = vim.fs.normalize(name)
    return vim.uv.fs_stat(name) and name or nil
  end
  local folder = require("notedown.window").folder(buf)
  while folder and folder ~= "" do
    local path = vim.fs.joinpath(folder, name)
    if vim.uv.fs_stat(path) then return path end
    local above = vim.fs.dirname(folder)
    folder = above ~= folder and above or nil
  end
end

local files = {} -- by path: { version, list, by_key }

-- The sources the note can cite: { path, version, list, by_key }, or nil without a file.
function M.sources(buf)
  local path = find(buf)
  local stat = path and vim.uv.fs_stat(path)
  if not stat then return nil end
  local version = ("%d.%d %d"):format(stat.mtime.sec, stat.mtime.nsec, stat.size)
  if not files[path] or files[path].version ~= version then
    local file = io.open(path, "rb")
    local list = M.parse(file and file:read("*a"):gsub("\r\n", "\n") or "")
    if file then file:close() end
    local by_key = {}
    for _, source in ipairs(list) do by_key[source.key:lower()] = by_key[source.key:lower()] or source end
    files[path] = { path = path, version = version, list = list, by_key = by_key }
  end
  return files[path]
end

-- What sources() would return, to compare: it changes when the file does.
function M.version(buf)
  local sources = M.sources(buf)
  return sources and sources.path .. " " .. sources.version or ""
end

-- The source that's cited by an @ at this byte of a line, and where its key ends.
function M.at(sources, line, from)
  local key = line:match("^@([^%s,;(){}%[%]\"'“”]+)", from) or ""
  while key ~= "" do
    local source = sources.by_key[key:lower()]
    if source then return source, from + 1 + #key end
    -- Without what follows, as in "@knuth." or "@knuth's".
    key = key:match("^(.*)[^%w\128-\255]") or ""
  end
end

-- Adds the list at the end of the note, for render.lua. `cited` has its sources in order, and
-- picture(tex) is from pieces.lua.
function M.marks(scan, add, columns, cited, picture)
  if #cited == 0 then return end
  local pieces, group = require("notedown.pieces"), "NotedownFootnote"
  local lines = { { { "" } }, { { ("─"):rep(20), group } } }
  local hang = #tostring(#cited) + 3
  for n, source in ipairs(cited) do
    local text = M.describe(source).text
    local shown = pieces.render(text, 1, #text, {}, pieces.math(text), picture, group)
    for i, line in ipairs(require("notedown.paragraphs").lines(shown, math.max(1, columns - hang - 1))) do
      local start = i == 1 and "[" .. n .. "] " or ""
      lines[#lines + 1] = vim.list_extend({ { start .. (" "):rep(hang - #start), group } }, vim.tbl_map(pieces.chunk, line[1]))
    end
  end
  -- Past the end, since the last line may be hidden or folded.
  add(#scan.lines, 0, false, { virt_lines = lines, virt_lines_above = true })
end

return M
