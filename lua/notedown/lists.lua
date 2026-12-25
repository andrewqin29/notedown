-- Keys for writing lists:
--
--   Enter, or o    starts the next item
--   Tab, Shift-Tab moves the item, with those under it, a level in or out
--   Enter in an empty item moves it out a level, or ends the list
--
-- Items start with a bullet, a number or a checkbox. Enter after a >> tag also adds its
-- <<.
--
-- Markdown only has indents, not levels: an item belongs to the one above if it starts
-- at or past that one's text, which is 3 columns for "1. " and 2 for "- ". So moving an
-- item can mean moving the lines after it too. Numbers that were counting up are
-- renumbered, and others (exercises 3, 7, 12) are kept.
--
-- Outside lists, the keys do what they did before, including mappings such as
-- nvim-autopairs'. Snippets go first. In an item, Tab moves it even if blink.cmp's
-- popup is open, because that opens on every word; only while typing an @name does Tab
-- go to it.

local M = {}

local BULLET, NUMBER, BOX = "bullet", "number", "box"

local function width(space) return vim.fn.strdisplaywidth(space) end

-- Parses a line as a list item, or returns nil. Fields: kind, indent and content (the
-- columns where the item and its text start), mark, number, delimiter, box (a checkbox
-- after the bullet, with its space) and start (the byte where its text starts, from 0).
local function parse(line)
  local space, rest = line:match("^(%s*)(.*)$")
  local item = { indent = width(space) }
  if rest:match("^%[[x%-]%]%s") then
    item.kind, item.mark, item.box = BOX, "", rest:sub(1, 4)
    -- Indent what's under it by 2, since markdown would read 4 as code.
    item.content, item.start = item.indent + 2, #space + 4
    return item
  end
  local bare = rest:gsub("%s", "")
  if bare:match("^%-%-%-+$") or bare:match("^%*%*%*+$") then return end -- a horizontal line
  local number, delimiter = rest:match("^(%d+)([.)])%s")
  if number and #number < 10 then
    item.kind, item.number, item.delimiter, item.mark = NUMBER, tonumber(number), delimiter, number .. delimiter
  else
    item.kind, item.mark = BULLET, rest:match("^([-*+])%s")
    if not item.mark then return end
  end
  local after = rest:sub(#item.mark + 1)
  local gap = #after:match("^%s*")
  if gap > 4 or gap == #after then gap = 1 end
  item.content = item.indent + #item.mark + gap
  item.start = #space + #item.mark + gap
  item.box = after:sub(gap + 1):match("^%[[x%-]%]%s") or after:sub(gap + 1):match("^%[[x%-]%]$")
  item.start = item.start + #(item.box or "")
  return item
end

M.parse = parse

-- The items of the list around the row, in order. Adds to each: row, last (the last row
-- of its text), blocks (the >> blocks in it), parent (the item it's in) and follows ("next"
-- if its number is one more than the previous item's, "same" if equal). `fresh` is the row of a new item, which
-- isn't counted as a previous one.
local function list_around(buf, row, fresh)
  local scan = require("notedown.blocks").scan(buf)
  local lines = scan.lines
  -- The rows of indented blocks, which belong to an item, with the outermost block. Not if
  -- the cursor is in it, since then the list is inside the block.
  local inside = {}
  for _, block in ipairs(scan.blocks) do
    if block.indent > 0 and (row < block.first or row > block.last) then
      for r = block.first, block.last do
        if not inside[r] or block.first < inside[r].first then inside[r] = block end
      end
    end
  end
  -- Whether the list ends before this row: at another tag, a heading, or an unindented
  -- paragraph.
  local function ends(r)
    if inside[r] then return false end
    local line = lines[r + 1]
    if not line or scan.fenced[r] or scan.verbatim[r] or line:match("^#+%s") then return true end
    return line:match("^%S") and not parse(line) and not (lines[r] or ""):find("%S")
  end
  local first, last = row, row
  while first > 0 and not ends(first - 1) do first = first - 1 end
  while not ends(last + 1) do last = last + 1 end

  local items, open, before = {}, {}, {}
  for r = first, last do
    local item = not inside[r] and parse(lines[r + 1])
    if inside[r] then
      if inside[r].first == r and #open > 0 then
        local owner = open[1]
        for _, other in ipairs(open) do owner = other.content <= inside[r].indent and other or owner end
        table.insert(owner.blocks, inside[r])
      end
    elseif item then
      while #open > 0 and item.indent < open[#open].content do open[#open] = nil end
      local parent = open[#open]
      item.row, item.last, item.parent, item.blocks = r, r, parent, {}
      items[#items + 1], open[#open + 1] = item, item
      local previous = before[parent or 0]
      if previous and previous.number and item.number then
        item.follows = item.number == previous.number + 1 and "next" or item.number == previous.number and "same" or nil
      end
      if r ~= fresh then before[parent or 0] = item end
    elseif #items > 0 and lines[r + 1]:find("%S") then
      items[#items].last = r
    end
  end
  return items, scan, inside
end

-- Rewrites the lines of the items to match their parents. `moved` is the item that was
-- moved or added, and `scan` and `inside` are from list_around. Keeps the cursor on the same text.
local function write(buf, items, scan, moved, inside)
  local lines, pad = scan.lines, scan.pad
  local cursor = vim.api.nvim_win_get_cursor(0)
  local before = {} -- the last item so far, by parent
  local tick = vim.api.nvim_buf_get_changedtick(buf)
  local shifted = false
  for _, item in ipairs(items) do
    local parent, previous = item.parent, before[item.parent or 0]
    before[parent or 0] = item
    local mark = item.to_mark or item.mark
    if item.number then
      local counted = previous and previous.to_number
      if item == moved or item.follows then
        local same = item.follows == "same" or item == moved and item.same
        item.to_number = counted and counted + (same and 0 or 1) or 1
      else
        item.to_number = item.number
      end
      mark = item.to_number .. item.delimiter
    end

    local least = parent and parent.to_content or 0
    local indent
    if item == moved then
      indent = previous and previous.to_indent or least
    elseif parent then
      indent = item.indent + parent.to_content - (item.was or parent).content
      indent = math.max(least, math.min(indent, least + 3, previous and previous.to_content - 1 or math.huge))
    else
      indent = item.indent
    end
    item.to_indent = indent
    item.to_content = item.content + indent - item.indent + #mark - #item.mark

    local line = lines[item.row + 1]
    local space = #line:match("^%s*")
    local head = (indent == item.indent and line:sub(1, space) or (" "):rep(indent)) .. mark
    if head ~= line:sub(1, space + #item.mark) then
      vim.api.nvim_buf_set_text(buf, item.row, pad[item.row], item.row, pad[item.row] + space + #item.mark, { head })
      if cursor[1] == item.row + 1 then cursor[2] = math.max(cursor[2] + #head - space - #item.mark, 0) end
    end
    local by = item.to_content - item.content
    for r = item.row + 1, by ~= 0 and item.last or item.row do
      local indented = lines[r + 1]:match("^%s+")
      if indented and lines[r + 1]:find("%S") and not inside[r] then
        vim.api.nvim_buf_set_text(buf, r, pad[r], r, pad[r] + #indented, { (" "):rep(math.max(width(indented) + by, 0)) })
      end
    end
    -- In blocks, only change the spaces in front, since code may be indented with tabs.
    for _, block in ipairs(by ~= 0 and item.blocks or {}) do
      for r = block.first, block.last do
        local spaces = math.min(#lines[r + 1]:match("^ *"), math.max(-by, 0))
        if lines[r + 1] ~= "" then vim.api.nvim_buf_set_text(buf, r, 0, r, spaces, { (" "):rep(by) }) end
      end
      shifted = true
    end
  end
  -- Outputs are read-only, but they move with their item.
  if shifted then require("notedown.locked").accept(buf) end
  -- Insert mode counts the next line break against the last line saved for undo.
  -- After renumbering, save the cursor line last or undo can remove text below it.
  if vim.api.nvim_buf_get_changedtick(buf) ~= tick then
    local row = cursor[1] - 1
    vim.api.nvim_buf_set_text(buf, row, 0, row, 0, { "" })
  end
  vim.api.nvim_win_set_cursor(0, cursor)
end

-- Gives an item the same kind of bullet or number as another one. `mark` is what its
-- line has now, and `to_mark` what it will get.
local function match_mark(item, other)
  if not other or item.kind == BOX or other.kind == BOX then return end
  item.kind, item.to_mark, item.number, item.delimiter = other.kind, other.mark, other.number, other.delimiter
  item.same = other.follows == "same"
end

local function find(items, row)
  for i, item in ipairs(items) do
    if item.row == row then return i, item end
  end
end

-- Moves the cursor's item in (1), under the item before it, or out (-1). When moving
-- out, the items that followed it at the same level go under it.
function M.move(by)
  local buf, row = vim.api.nvim_get_current_buf(), vim.api.nvim_win_get_cursor(0)[1] - 1
  local items, scan, inside = list_around(buf, row)
  local at, item = find(items, row)
  if not item then return end
  if by > 0 then
    local into, beside
    for i = 1, at - 1 do
      if items[i].parent == item.parent then into, beside = items[i], nil
      elseif items[i].parent == into then beside = items[i] end
    end
    if not into then return end -- the first item can't go under anything
    item.parent = into
    match_mark(item, beside)
  else
    local out = item.parent
    if not out then return end
    for i = at + 1, #items do
      if items[i].parent == out then items[i].parent, items[i].was = item, out end
    end
    item.parent = out.parent
    match_mark(item, out)
  end
  write(buf, items, scan, item, inside)
end

-- Called after a new item is added on the cursor's line. Renumbers the items after it,
-- takes in the ones that now belong to it, and removes spaces left by splitting the
-- line.
function M.added()
  local buf, cursor = vim.api.nvim_get_current_buf(), vim.api.nvim_win_get_cursor(0)
  local row = cursor[1] - 1
  local above, line = unpack(vim.api.nvim_buf_get_lines(buf, row - 1, row + 1, false))
  local item = parse(above)
  local kept = math.max(#above:gsub("%s+$", ""), item and item.start or 0)
  if kept < #above then vim.api.nvim_buf_set_text(buf, row - 1, kept, row - 1, #above, {}) end
  local space = #line:sub(cursor[2] + 1):match("^%s*")
  if space > 0 then vim.api.nvim_buf_set_text(buf, row, cursor[2], row, cursor[2] + space, {}) end

  local items, scan, inside = list_around(buf, row, row)
  local at, new = find(items, row)
  if not new then return end
  for i, other in ipairs(items) do
    if i ~= at and other.parent == new.parent and other.follows == "same" then new.same = true end
  end
  write(buf, items, scan, new, inside)
end

-- Ends the list, replacing the cursor's empty item with a blank line. Where there's
-- text above or below, adds another one, so that new text doesn't join it.
function M.finish()
  local buf, row = vim.api.nvim_get_current_buf(), vim.api.nvim_win_get_cursor(0)[1] - 1
  local scan = require("notedown.blocks").scan(buf)
  local function text(r) return (scan.lines[r + 1] or ""):find("%S") and not scan.fenced[r] and not scan.verbatim[r] end
  local above, below = text(row - 1), text(row + 1)
  local new = { "" }
  if above then new[#new + 1] = "" end
  if below then new[#new + 1] = "" end
  local at = above and 2 or 1 -- the cursor's
  new[at] = scan.raw[row + 1]:sub(1, scan.pad[row])
  vim.api.nvim_buf_set_lines(buf, row, row + 1, false, new)
  vim.api.nvim_win_set_cursor(0, { row + at, #new[at] })
end

local function codes(keys) return vim.api.nvim_replace_termcodes(keys, true, true, true) end

-- Types keys, ignoring mappings, ahead of any already waiting.
local function feed(keys) vim.api.nvim_feedkeys(keys, "in", false) end

-- The commands we map the keys to, and the mappings that Tab and Shift-Tab had before.
local CALLS = {
  ["<CR>"] = "<Cmd>lua require('notedown.lists').enter()<CR>",
  ["<Tab>"] = "<Cmd>lua require('notedown.lists').tab(1)<CR>",
  ["<S-Tab>"] = "<Cmd>lua require('notedown.lists').tab(-1)<CR>",
}
local INDENT = "<Cmd>lua require('notedown.indent').line()<CR>"
local earlier = {}

vim.api.nvim_create_autocmd("BufUnload", {
  group = vim.api.nvim_create_augroup("notedown.lists", { clear = true }),
  callback = function(ev) earlier[ev.buf] = nil end,
})

-- Does what the key would do without notedown: the buffer's earlier mapping, then the
-- global one, then the key itself.
local function otherwise(key)
  local maps = vim.api.nvim_get_keymap("i")
  local before = (earlier[vim.api.nvim_get_current_buf()] or {})[key]
  if before then table.insert(maps, 1, before) end
  for _, map in ipairs(maps) do
    if codes(map.lhs) == codes(key) then
      if map.expr ~= 1 and map.callback then return map.callback() end
      local out = map.expr ~= 1 and codes(map.rhs or "") or map.callback and map.callback() or map.rhs and vim.api.nvim_eval(map.rhs)
      if map.expr == 1 and map.replace_keycodes == 1 then out = codes(out or "") end
      -- blink.cmp's mapping calls the one it replaced, which could be ours. Avoid a
      -- loop.
      if out ~= codes(CALLS[key]) then
        -- Expand abbreviations here too, since nvim-autopairs' Enter doesn't.
        if key == "<CR>" and map.expr == 1 and vim.fn.pumvisible() == 0 then out = codes("<C-]>") .. (out or "") end
        return vim.api.nvim_feedkeys(out or "", map.noremap == 1 and "in" or "im", false)
      end
    end
  end
  -- Ctrl-] first expands any abbreviation, which a mapping would skip.
  feed(codes(key == "<CR>" and "<C-]><CR>" or key))
end

local function in_snippet(direction)
  local blink = package.loaded["blink.cmp"]
  return vim.snippet and vim.snippet.active({ direction = direction })
    or blink and blink.snippet_active and blink.snippet_active({ direction = direction })
end

-- The keys that type a new item after this one. Typing them, rather than changing the
-- text, lets . repeat it.
local function next_item(item, items)
  local mark = item.mark
  if item.number then
    local same = item.follows == "same"
    for _, other in ipairs(items) do
      same = same or other.parent == item.parent and other.follows == "same"
    end
    mark = item.number + (same and 0 or 1) .. item.delimiter
  end
  -- 0 Ctrl-D removes any indent Neovim added.
  return codes("0<C-d>") .. (" "):rep(item.pad + item.indent) .. mark .. (mark ~= "" and " " or "")
    .. (item.box and "[-] " or "") .. codes("<Cmd>lua require('notedown.lists').added()<CR>")
end

-- The cursor's item, all items of its list, the cursor's byte (as in blocks.lua), and
-- whether the item is empty.
local function here()
  local buf, cursor = vim.api.nvim_get_current_buf(), vim.api.nvim_win_get_cursor(0)
  local row = cursor[1] - 1
  local scan = require("notedown.blocks").scan(buf)
  if scan.fenced[row] or scan.verbatim[row] or not parse(scan.lines[row + 1] or "") then return end
  local items = list_around(buf, row)
  local _, item = find(items, row)
  item.pad = scan.pad[row]
  return item, items, cursor[2] - item.pad, not scan.lines[row + 1]:find("%S", item.start + 1)
end

-- Whether the cursor is after a >> tag without a <<. With `anywhere`, or on that line
-- at all.
local function at_tag(anywhere)
  local row, col = unpack(vim.api.nvim_win_get_cursor(0))
  local line = vim.api.nvim_get_current_line()
  return line:find("^%s*>>") and (anywhere or not line:find("%S", col + 1))
    and require("notedown.blocks").unclosed(0, row - 1)
end

-- Adds the << for the tag on the cursor's line, and puts the cursor on a new line in
-- between.
local function close_tag()
  local row = vim.api.nvim_win_get_cursor(0)[1]
  local indent = vim.api.nvim_get_current_line():match("^%s*")
  local inside = indent .. require("notedown.autoindent").step()
  vim.api.nvim_buf_set_lines(0, row, row, false, { inside, indent .. "<<" })
  vim.api.nvim_win_set_cursor(0, { row + 1, #inside })
end

-- If the user typed a << themselves, just above the one we added, delete ours.
local function typed_close()
  local row = vim.api.nvim_win_get_cursor(0)[1]
  local lines = vim.api.nvim_buf_get_lines(0, row - 1, row + 1, false)
  if not (lines[1]:find("^%s*<<%s*$") and lines[2] and lines[2]:find("^%s*<<%s*$")) then return end
  local ours = false
  for _, block in ipairs(require("notedown.blocks").scan(0).blocks) do
    if block.last == row then return end -- it belongs to another block
    ours = ours or block.last == row - 1
  end
  if ours then vim.api.nvim_buf_set_lines(0, row, row + 1, false, {}) end
end

function M.enter()
  require("notedown.indent").take(vim.api.nvim_get_current_buf())
  if vim.fn.pumvisible() == 0 then typed_close() end
  if vim.fn.pumvisible() == 0 and at_tag() then return close_tag() end
  if vim.fn.pumvisible() == 0 and require("notedown.indent").here() then
    -- Check now, because Neovim only reports the text as changed after this key.
    require("notedown.indent").again(true)
    feed(codes(INDENT)) -- runs after the new line is added, which is typed ahead of it
    return otherwise("<CR>")
  end
  local item, items, col, empty = here()
  if not item or col < item.start or vim.fn.pumvisible() == 1 then return otherwise("<CR>") end
  if not empty then
    feed(codes("<C-]><CR>") .. next_item(item, items))
  elseif item.parent then
    M.move(-1)
  else
    M.finish()
  end
end

function M.tab(by)
  local item, _, col = here()
  local name = item and vim.api.nvim_get_current_line():sub(1, item.pad + col):find("@%S*$")
  if not item or name or vim.fn.pumvisible() == 1 or in_snippet(by) then
    return otherwise(by > 0 and "<Tab>" or "<S-Tab>")
  end
  local blink = package.loaded["blink.cmp"]
  if blink then blink.hide() end
  M.move(by)
end

local function open_above()
  require("notedown.indent").take(vim.api.nvim_get_current_buf())
  return require("notedown.indent").here() and "O" .. codes(INDENT) or "O"
end

local function open_below()
  require("notedown.indent").take(vim.api.nvim_get_current_buf())
  if at_tag(true) then return "A" .. codes(CALLS["<CR>"]) end
  if require("notedown.indent").here() then return "o" .. codes(INDENT) end
  local item, items, _, empty = here()
  if not item or empty then return "o" end
  return "o" .. next_item(item, items)
end

function M.attach(buf)
  -- <Cmd> rather than an expr mapping, which Neovim would run before the previous
  -- letter has been inserted.
  local function insert(key, desc) vim.keymap.set("i", key, CALLS[key], { buffer = buf, desc = desc }) end
  local function tabs()
    insert("<Tab>", "List item a level in, or a tab")
    insert("<S-Tab>", "List item a level out")
  end
  insert("<CR>", "Next list item, or a new line")
  tabs()
  -- blink.cmp maps Tab in each buffer when insert mode starts, so map ours again after
  -- it.
  vim.api.nvim_create_autocmd("InsertEnter", {
    group = vim.api.nvim_create_augroup("notedown.lists." .. buf, { clear = true }),
    buffer = buf,
    callback = vim.schedule_wrap(function()
      if vim.api.nvim_get_current_buf() ~= buf then return end
      for _, key in ipairs({ "<Tab>", "<S-Tab>" }) do
        local map = vim.fn.maparg(key, "i", false, true)
        if map.buffer == 1 and map.rhs ~= CALLS[key] then
          earlier[buf] = earlier[buf] or {}
          earlier[buf][key] = map
        end
      end
      tabs()
    end),
  })
  vim.keymap.set("n", "o", open_below,
    { buffer = buf, expr = true, replace_keycodes = false, desc = "Next list item, or a new line" })
  vim.keymap.set("n", "O", open_above,
    { buffer = buf, expr = true, replace_keycodes = false, desc = "A new line above" })
  require("notedown.indent").attach(buf)
end

return M
