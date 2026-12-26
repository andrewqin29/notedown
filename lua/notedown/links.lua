-- Links, written [text](address) or as a bare web address. Enter opens the one under
-- the cursor:
--
--   [docs](https://neovim.io)      in the browser
--   [rings](algebra/rings.nd)      here, as any text file; a note that doesn't exist
--                                  is created when it's first saved
--   [ideals](rings.nd#Ideals)      the note, at that heading
--   [above](#Ideals)               a heading in this note
--   [paper](papers/galois.pdf)     with the system's program for PDFs, pictures, etc.
--   @lagrange                      the theorem with that label (theorems.lua)
--   @knuth                         the source with that key in the .bib file (citations.lua)
--   @lagrange                      or the theorem of another note in the project (index.lua)
--
-- Paths are relative to the note's folder, unless they start with / or ~. They can
-- contain spaces. Links to a missing file or heading are dimmed, and links to web pages
-- and notes are underlined.

local citations = require("notedown.citations")
local index = require("notedown.index")
local theorems = require("notedown.theorems")
local util = require("notedown.util")

local M = {}

local cache = setmetatable({}, { __mode = "k" }) -- keyed by scan (blocks.lua); a change to the note makes a new scan
local unknown = setmetatable({}, { __mode = "k" }) -- the same, for M.unknown
local cited = setmetatable({}, { __mode = "k" }) -- and for M.cited
local versions = setmetatable({}, { __mode = "k" }) -- what the list was made with: { bib (of the .bib file), index (index.lua) }

-- Inside these, brackets and web addresses are just text.
local OPAQUE = { code_span = true, latex_block = true, image = true, inline_link = true, uri_autolink = true,
  html_tag = true }

-- All links in the note, in any order. Each has row, col, end_row and end_col (from 0,
-- end exclusive), address, and some of:
--
--   text     the byte range of its text, if on one row
--   spaces   true if its path has spaces, so markdown's parser doesn't see it as a link
--   titled   true if it has a "title", which we hide
--   bare     true for a web address on its own
--   theorem  the block a reference points to (it has no address)
function M.list(buf, scan)
  if cache[scan] and (versions[scan].index or index.version) == index.version then return cache[scan] end
  local list = {}
  cache[scan], unknown[scan], cited[scan], versions[scan] = list, {}, {}, {}
  local flat = require("notedown.syntax_tree").flat(buf) -- the buffer that the nodes are in

  local function taken(root, row, col)
    local node = root:named_descendant_for_range(row, col, row, col + 1)
    while node do
      if OPAQUE[node:type()] then return true end
      node = node:parent()
    end
    return false
  end

  local function parsed(node)
    local type = node:type()
    if type == "inline_link" or type == "uri_autolink" then
      local row, col, end_row, end_col = node:range()
      if scan.verbatim[row] then return end
      local link = { row = row, col = col, end_row = end_row, end_col = end_col }
      if type == "uri_autolink" then
        link.address = vim.treesitter.get_node_text(node, flat):sub(2, -2)
      else
        for child in node:iter_children() do
          if child:type() == "link_destination" then
            link.address = vim.treesitter.get_node_text(child, flat):gsub("^<(.*)>$", "%1")
          elseif child:type() == "link_title" then
            link.titled = true
          elseif child:type() == "link_text" then
            local first, from, last, to = child:range()
            if first == row and last == row then link.text = { from, to } end
          end
        end
      end
      if link.address and link.address ~= "" then list[#list + 1] = link end
      return
    end
    for child in node:iter_children() do parsed(child) end
  end

  for _, root in ipairs(require("notedown.inline").with(buf, scan, { "](", "://", "@" })) do
    parsed(root)
    local first, _, last = root:range()
    for row = first, last do
      local line = not scan.verbatim[row] and scan.lines[row + 1] or ""
      for from, text_end, address, to in line:gmatch("()%[[^%[%]]+()%]%(([^()]*)%)()") do
        local path = address:match("^[^#]*")
        if address:find("%s") and (path == "" or path:find("%.%w+$")) and line:sub(from - 1, from - 1) ~= "!"
          and not taken(root, row, from - 1) then
          list[#list + 1] = { row = row, col = from - 1, end_row = row, end_col = to - 1, address = address,
            text = { from, text_end - 1 }, spaces = true }
        end
      end
      for from, address in line:gmatch("()(https?://[^%s<>]+)") do
        -- Stop at an unmatched ), as in "(see
        -- https://en.wikipedia.org/wiki/Group_(mathematics))".
        local depth = 0
        for at, bracket in address:gmatch("()([()])") do
          depth = depth + (bracket == "(" and 1 or -1)
          if depth < 0 then
            address = address:sub(1, at - 1)
            break
          end
        end
        address = address:gsub("[.,;:!?'\"*_]+$", "")
        if not taken(root, row, from - 1) then
          list[#list + 1] = { row = row, col = from - 1, end_row = row, end_col = from - 1 + #address, address = address,
            bare = true }
        end
      end
      local refs, others = {}, {}
      if line:find("@", 1, true) then refs, others = theorems.references(buf, scan, line) end
      local sources = #others > 0 and citations.sources(buf)
      if #others > 0 then versions[scan].bib = versions[scan].bib or citations.version(buf) end
      for _, word in ipairs(others) do
        local source, to, other
        if sources then source, to = citations.at(sources, line, word[1]) end
        local covered = taken(root, row, word[1] - 1)
        if not covered and not source then
          other = index.find(buf, word[3])
          versions[scan].index = index.version
        end
        if covered then
          -- (in code or a link)
        elseif other then
          list[#list + 1] = { row = row, col = word[1] - 1, end_row = row, end_col = word[2] - 1, other = other }
        elseif source then
          list[#list + 1] = { row = row, col = word[1] - 1, end_row = row, end_col = to - 1, source = source, file = sources.path }
        else
          table.insert(unknown[scan], { row = row, col = word[1] - 1, end_col = word[2] - 1, label = word[3] })
        end
      end
      for _, ref in ipairs(refs) do
        if not taken(root, row, ref[1] - 1) then
          list[#list + 1] = { row = row, col = ref[1] - 1, end_row = row, end_col = ref[2] - 1, theorem = ref[3] }
        end
      end
    end
  end
  -- Number the sources in the order they're first cited.
  local cites, numbers = vim.tbl_filter(function(link) return link.source ~= nil end, list), {}
  table.sort(cites, function(a, b) return a.row < b.row or a.row == b.row and a.col < b.col end)
  for _, link in ipairs(cites) do
    local source = link.source
    if not numbers[source] then
      table.insert(cited[scan], source)
      numbers[source] = #cited[scan]
    end
    link.number = numbers[source]
  end
  return list
end

-- The sources that the note cites, in order.
function M.cited(buf, scan)
  M.list(buf, scan)
  return cited[scan]
end

-- The words after an @ that aren't a theorem's label, each { row, col, end_col, label }.
function M.unknown(buf, scan)
  M.list(buf, scan)
  return unknown[scan]
end

-- Headings are compared in this form: "The Third Theorem!" is the-third-theorem. Other
-- programs write links to headings this way too.
local slug = theorems.slug

local rows = setmetatable({}, { __mode = "k" }) -- by the list of headings: each one's row, by slug

-- The row of a heading (from 0), or nil.
local function find_heading(buf, name)
  local list = require("notedown.headings").list(buf)
  if not rows[list] then
    rows[list] = {}
    for _, heading in ipairs(list) do
      local key = slug(heading.text)
      rows[list][key] = rows[list][key] or heading.row
    end
  end
  return rows[list][slug(name)]
end

-- Parses an address into { url }, or { path, heading } with either part optional.
local function target(buf, address)
  if address:find("^%a[%w+.-]+://") and not address:find("^file://") or address:find("^mailto:") then
    return { url = address }
  end
  if address:find("^file://") then return { path = require("notedown.uri").to_fname(address) } end
  address = require("notedown.uri").decode(address)
  local function full(path) return util.full_path(path, require("notedown.window").folder(buf)) end
  -- Check the whole address first, since a file name can contain a #.
  if address:sub(1, 1) ~= "#" and vim.uv.fs_stat(full(address)) then return { path = full(address) } end
  local path, heading = address:match("^([^#]*)#?(.*)$")
  return { path = path ~= "" and full(path) or nil, heading = heading ~= "" and heading or nil }
end

local function missing(buf, link)
  if not link.address then return false end
  local to = target(buf, link.address)
  if to.path then return vim.uv.fs_stat(to.path) == nil end
  return to.heading ~= nil and find_heading(buf, to.heading) == nil
end

-- What's missing for a link to work, for diagnostics.lua, or nil.
function M.problem(buf, link)
  if not missing(buf, link) then return nil end
  local to = target(buf, link.address)
  return to.path and "there's no file " .. vim.fn.fnamemodify(to.path, ":~:.") or "there's no heading " .. to.heading
end

-- Whether the link goes to a web page or another note.
local function leaves(buf, link)
  if not link.address then return false end
  local to = target(buf, link.address)
  return to.url ~= nil or to.path ~= nil and to.path:find("%.nd$") ~= nil
end

-- For export.lua: the web address a link opens, or the row in this note it jumps to.
function M.place(buf, link)
  if link.theorem then return nil, link.theorem.first end
  if not link.address then return nil end
  local to = target(buf, link.address)
  return to.url, not to.url and not to.path and to.heading and find_heading(buf, to.heading) or nil
end

-- Adds the marks for render.lua.
function M.marks(buf, scan, add)
  for _, link in ipairs(M.list(buf, scan)) do
    if link.bare then
      add(link.row, link.col, false, { end_col = link.end_col, hl_group = "@markup.link.url.notedown_inline" })
    end
    if link.theorem or link.source or link.other then
      local other = link.other and link.other.reference
      if other and link.other.path ~= vim.api.nvim_buf_get_name(vim.b[buf].notedown_live or buf) then
        other = ("%s (%s)"):format(other, vim.fn.fnamemodify(link.other.path, ":t:r"))
      end
      add(link.row, link.col, true, {
        end_col = link.end_col,
        conceal = "",
        virt_text = { { other or link.source and "[" .. link.number .. "]" or theorems.reference(link.theorem), "@markup.link.label.notedown_inline" } },
        virt_text_pos = "inline",
      })
    end
    if link.spaces then
      add(link.row, link.col, true, { end_col = link.text[1], conceal = "" })
      add(link.row, link.text[2], true, { end_col = link.end_col, conceal = "" })
      add(link.row, link.text[1], false, { end_col = link.text[2], hl_group = "@markup.link.label.notedown_inline" })
    end
    if link.titled and link.text and link.row == link.end_row then
      -- Also hides the space before the title.
      add(link.row, link.text[2], true, { end_col = link.end_col, conceal = "" })
    end
    local from, to = link.col, link.end_col
    if link.text then
      from, to = link.text[1], link.text[2]
    elseif not link.bare then
      from, to = from + 1, to - 1 -- leave out the < and >
    end
    if leaves(buf, link) and link.row == link.end_row then
      add(link.row, from, false, { end_col = to, hl_group = "NotedownLinkUnderline" })
    end
    link.missing = missing(buf, link)
    if link.missing and link.text then
      add(link.row, link.text[1], false, { end_col = link.text[2], hl_group = "NotedownLinkMissing", priority = 200 })
    end
  end
end

-- Whether a linked file was created or deleted, or the .bib file changed, since the last render.
function M.outdated(buf)
  local scan = require("notedown.blocks").scan(buf)
  local list = M.list(buf, scan)
  if versions[scan].bib and versions[scan].bib ~= citations.version(buf) then
    cache[scan] = nil
    return true
  end
  if versions[scan].index then index.check(buf) end
  for _, link in ipairs(list) do
    if link.missing ~= nil and link.missing ~= missing(buf, link) then return true end
  end
  return false
end

local function under_cursor(buf)
  local row, col = unpack(vim.api.nvim_win_get_cursor(0))
  row = row - 1
  local scan = require("notedown.blocks").scan(buf)
  col = col - (scan.pad[row] or 0)
  for _, link in ipairs(M.list(buf, scan)) do
    local after = row > link.row or row == link.row and col >= link.col
    local before = row < link.end_row or row == link.end_row and col < link.end_col
    if after and before then return link end
  end
end

local function go_to(row, opened)
  if not opened then vim.cmd("normal! m'") end
  vim.api.nvim_win_set_cursor(0, { row + 1, 0 })
  vim.cmd("normal! zv")
end

-- Adds to the jump list, so Ctrl-o comes back. If the note was just opened it doesn't,
-- so that Ctrl-o goes to the previous note.
local function go_to_heading(name, opened)
  local row = find_heading(vim.api.nvim_get_current_buf(), name)
  if not row then return util.warn("no heading " .. name) end
  go_to(row, opened)
end

-- Whether the file is text that Neovim can show.
local function is_text(path)
  local file = io.open(path, "rb")
  local start = file and file:read(1024) or ""
  if file then file:close() end
  return not start:find("%z") and start:sub(1, 5) ~= "%PDF-"
end

local function open_file(to)
  local stat = vim.uv.fs_stat(to.path)
  if not stat and not to.path:find("%.nd$") then return util.warn("no file " .. vim.fn.fnamemodify(to.path, ":~")) end
  if stat and stat.type == "file" and not is_text(to.path) then
    local _, problem = vim.ui.open(to.path)
    return problem and util.warn(problem)
  end
  require("notedown.live").to_editor()
  local ok, problem = pcall(vim.cmd.edit, vim.fn.fnameescape(to.path))
  if not ok then return util.warn((tostring(problem):gsub("^.-(E%d+:)", "%1"))) end
  if stat then
    if to.heading then go_to_heading(to.heading, true) end
  else
    -- Create the new note's folder too, when it's saved.
    vim.api.nvim_create_autocmd("BufWritePre", {
      buffer = 0,
      once = true,
      callback = function() vim.fn.mkdir(vim.fs.dirname(to.path), "p") end,
    })
  end
  -- Also in a note that's open but was never saved.
  if to.row then go_to(math.min(to.row, vim.api.nvim_buf_line_count(0) - 1), true) end
end

-- Goes to a row of a note: { path, row }.
function M.go(place)
  if place.path == vim.api.nvim_buf_get_name(0) then return go_to(math.min(place.row, vim.api.nvim_buf_line_count(0) - 1)) end
  open_file(place)
end

-- Opens the popup about the theorem or formula under the cursor, or that a reference there is
-- about (preview.lua). False if there isn't one.
function M.preview()
  local buf = vim.api.nvim_get_current_buf()
  local link = under_cursor(buf)
  local block = link and link.theorem
  if not link then
    local scan = require("notedown.blocks").scan(buf)
    theorems.list(buf, scan)
    block = scan.block[vim.api.nvim_win_get_cursor(0)[1] - 1]
    while block and not block.number do block = block.parents and block.parents[#block.parents] end
  end
  local about = link and link.other
    or block and { path = vim.api.nvim_buf_get_name(buf), row = block.first, label = block.label, reference = theorems.reference(block) }
  if about then require("notedown.preview").open(buf, about) end
  return about ~= nil
end

-- Opens the link under the cursor. False if there isn't one.
function M.follow()
  local buf = vim.api.nvim_get_current_buf()
  local link = under_cursor(buf)
  if not link then return false end
  if link.theorem then
    go_to(link.theorem.first)
    return true
  elseif link.source then
    open_file({ path = link.file, row = link.source.row })
    return true
  elseif link.other then
    require("notedown.preview").open(buf, vim.deepcopy(link.other))
    return true
  end
  local to = target(buf, link.address)
  if to.url then
    local _, problem = vim.ui.open(to.url)
    if problem then util.warn(problem) end
  elseif to.path then
    open_file(to)
  elseif to.heading then
    go_to_heading(to.heading)
  end
  return true
end

-- Does what Enter or Shift-Enter normally does, for when notedown has no use for it.
function M.otherwise(key)
  local count = vim.v.count > 0 and vim.v.count or ""
  for _, map in ipairs(vim.api.nvim_get_keymap("n")) do
    if map.lhs == key then
      if map.callback and map.expr ~= 1 then return map.callback() end
      if map.rhs and map.expr ~= 1 then
        return vim.api.nvim_feedkeys(count .. vim.keycode(map.rhs), map.noremap == 1 and "n" or "m", false)
      end
    end
  end
  vim.api.nvim_feedkeys(count .. vim.keycode(key), "n", false)
end

function M.attach(buf)
  vim.keymap.set("n", "<CR>", function()
    -- Check folds first, since a link in a folded line can't be seen.
    local folds = require("notedown.folds")
    if vim.fn.foldclosed(".") ~= -1 and folds.toggle() then return end
    if not (M.follow() or folds.toggle()) then M.otherwise("<CR>") end
  end, { buffer = buf, desc = "Open the link under the cursor, or fold the proof, example, problem or output" })
  vim.keymap.set("n", "K", function()
    if not M.preview() then M.otherwise("K") end
  end, { buffer = buf, desc = "Show the theorem, its proof and what refers to it" })
end

return M
