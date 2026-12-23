-- Links: [text](address), and web addresses on their own. Enter on one opens it:
--
--   [docs](https://neovim.io)      the browser
--   [rings](algebra/rings.nd)      the note, or any text file, here; a note that
--                                  doesn't exist is a new one, there once saved
--   [ideals](rings.nd#Ideals)      the note at that heading
--   [above](#Ideals)               that heading in this note
--   [paper](papers/galois.pdf)     whatever the system opens PDFs, pictures...
--                                  with
--   @lagrange                      the theorem with that label (theorems.lua)
--
-- A path is from the note's folder, or starts with / or ~. It can have spaces.
-- Links to a note or heading that isn't there are dimmed. Those to web pages and other
-- notes are underlined.

local theorems = require("notedown.theorems")

local M = {}

local cache = setmetatable({}, { __mode = "k" }) -- by scan (blocks.lua), made again after a change

-- Inside these, brackets and web addresses are only text.
local OPAQUE = { code_span = true, latex_block = true, image = true, inline_link = true, uri_autolink = true,
  html_tag = true }

-- Every link in the note, in no order: { row, col, end_row, end_col, address },
-- rows and bytes from 0, the end after its last. text is the bytes of its text
-- if it's all on row; spaces, whether markdown's parser doesn't take it for a
-- link, since its path has spaces; titled, whether it has a "title", which is hidden; bare, a web address on its own; theorem, the block a reference is to, which has
-- no address.
function M.list(buf, scan)
  if cache[scan] then return cache[scan] end
  local list = {}
  cache[scan] = list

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
        link.address = vim.treesitter.get_node_text(node, buf):sub(2, -2)
      else
        for child in node:iter_children() do
          if child:type() == "link_destination" then
            link.address = vim.treesitter.get_node_text(child, buf):gsub("^<(.*)>$", "%1")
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
        -- Up to a ) with no ( before it: "(see https://en.wikipedia.org/wiki/Group_(mathematics))".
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
      for _, ref in ipairs(line:find("@", 1, true) and theorems.references(buf, scan, line) or {}) do
        if not taken(root, row, ref[1] - 1) then
          list[#list + 1] = { row = row, col = ref[1] - 1, end_row = row, end_col = ref[2] - 1, theorem = ref[3] }
        end
      end
    end
  end
  return list
end

-- A heading as it's compared: "The Third Theorem!" as the-third-theorem, which
-- is also how other programs write links to it.
local slug = theorems.slug

-- The row of the heading, from 0.
local function find_heading(buf, name)
  for _, heading in ipairs(require("notedown.headings").list(buf)) do
    if slug(heading.text) == slug(name) then return heading.row end
  end
end

-- What an address in the note is: { url }, or { path, heading }, either of
-- which can be missing.
local function target(buf, address)
  if address:find("^%a[%w+.-]+://") and not address:find("^file://") or address:find("^mailto:") then
    return { url = address }
  end
  if address:find("^file://") then return { path = vim.uri_to_fname(address) } end
  address = vim.uri_decode(address)
  local function full(path)
    if not path:find("^[/~]") then path = vim.fs.dirname(vim.api.nvim_buf_get_name(buf)) .. "/" .. path end
    return vim.fs.normalize(path)
  end
  -- (a file can have a # in its name)
  if address:sub(1, 1) ~= "#" and vim.uv.fs_stat(full(address)) then return { path = full(address) } end
  local path, heading = address:match("^([^#]*)#?(.*)$")
  return { path = path ~= "" and full(path) or nil, heading = heading ~= "" and heading or nil }
end

local function missing(buf, link)
  if link.theorem then return false end
  local to = target(buf, link.address)
  if to.path then return vim.uv.fs_stat(to.path) == nil end
  return to.heading ~= nil and find_heading(buf, to.heading) == nil
end

-- Whether it goes to a web page or another note.
local function leaves(buf, link)
  if link.theorem then return false end
  local to = target(buf, link.address)
  return to.url ~= nil or to.path ~= nil and to.path:find("%.nd$") ~= nil
end

-- Where a link goes, for export.lua: a web address, or the row in this note, from 0.
function M.place(buf, link)
  if link.theorem then return nil, link.theorem.first end
  local to = target(buf, link.address)
  return to.url, not to.url and not to.path and to.heading and find_heading(buf, to.heading) or nil
end

-- Called by render.lua on every render.
function M.marks(buf, scan, add)
  for _, link in ipairs(M.list(buf, scan)) do
    if link.bare then
      add(link.row, link.col, false, { end_col = link.end_col, hl_group = "@markup.link.url.notedown_inline" })
    end
    if link.theorem then
      add(link.row, link.col, true, {
        end_col = link.end_col,
        conceal = "",
        virt_text = { { theorems.reference(link.theorem), "@markup.link.label.notedown_inline" } },
        virt_text_pos = "inline",
      })
    end
    if link.spaces then
      add(link.row, link.col, true, { end_col = link.text[1], conceal = "" })
      add(link.row, link.text[2], true, { end_col = link.end_col, conceal = "" })
      add(link.row, link.text[1], false, { end_col = link.text[2], hl_group = "@markup.link.label.notedown_inline" })
    end
    if link.titled and link.text and link.row == link.end_row then
      -- (the space before its title too)
      add(link.row, link.text[2], true, { end_col = link.end_col, conceal = "" })
    end
    local from, to = link.col, link.end_col
    if link.text then
      from, to = link.text[1], link.text[2]
    elseif not link.bare then
      from, to = from + 1, to - 1 -- (<https://...>)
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

-- Whether a link's file has come or gone since the last render.
function M.outdated(buf)
  for _, link in ipairs(M.list(buf, require("notedown.blocks").scan(buf))) do
    if link.missing ~= nil and link.missing ~= missing(buf, link) then return true end
  end
  return false
end

local function under_cursor(buf)
  local row, col = unpack(vim.api.nvim_win_get_cursor(0))
  row = row - 1
  for _, link in ipairs(M.list(buf, require("notedown.blocks").scan(buf))) do
    local after = row > link.row or row == link.row and col >= link.col
    local before = row < link.end_row or row == link.end_row and col < link.end_col
    if after and before then return link end
  end
end

local function warn(text) vim.notify("notedown: " .. text, vim.log.levels.WARN) end

local function go_to(row, opened)
  if not opened then vim.cmd("normal! m'") end
  vim.api.nvim_win_set_cursor(0, { row + 1, 0 })
  vim.cmd("normal! zv")
end

-- Ctrl-o comes back from it, unless the note was just opened: then it goes back
-- to the note before.
local function go_to_heading(name, opened)
  local row = find_heading(vim.api.nvim_get_current_buf(), name)
  if not row then return warn("no heading " .. name) end
  go_to(row, opened)
end

-- Whether nvim can show the file as text.
local function is_text(path)
  local file = io.open(path, "rb")
  local start = file and file:read(1024) or ""
  if file then file:close() end
  return not start:find("%z") and start:sub(1, 5) ~= "%PDF-"
end

local function open_file(to)
  local stat = vim.uv.fs_stat(to.path)
  if not stat and not to.path:find("%.nd$") then return warn("no file " .. vim.fn.fnamemodify(to.path, ":~")) end
  if stat and stat.type == "file" and not is_text(to.path) then
    local _, problem = vim.ui.open(to.path)
    return problem and warn(problem)
  end
  local ok, problem = pcall(vim.cmd.edit, vim.fn.fnameescape(to.path))
  if not ok then return warn((tostring(problem):gsub("^.-(E%d+:)", "%1"))) end
  if stat then
    if to.heading then go_to_heading(to.heading, true) end
  else
    -- (its folder may not be there either)
    vim.api.nvim_create_autocmd("BufWritePre", {
      buffer = 0,
      once = true,
      callback = function() vim.fn.mkdir(vim.fs.dirname(to.path), "p") end,
    })
  end
end

-- Open the link under the cursor. Whether there is one.
function M.follow()
  local buf = vim.api.nvim_get_current_buf()
  local link = under_cursor(buf)
  if not link then return false end
  if link.theorem then
    go_to(link.theorem.first)
    return true
  end
  local to = target(buf, link.address)
  if to.url then
    local _, problem = vim.ui.open(to.url)
    if problem then warn(problem) end
  elseif to.path then
    open_file(to)
  elseif to.heading then
    go_to_heading(to.heading)
  end
  return true
end

-- Enter, or Shift-Enter, where it does nothing of notedown's: what it is elsewhere.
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
    -- (a link in a folded line is hidden, or opens once it's unfolded)
    local folds = require("notedown.folds")
    if vim.fn.foldclosed(".") ~= -1 and folds.toggle() then return end
    if not (M.follow() or folds.toggle()) then M.otherwise("<CR>") end
  end, { buffer = buf, desc = "Open the link under the cursor, or fold the proof, example or output" })
end

return M
