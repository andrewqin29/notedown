-- Writing lists: Enter in an item (and o on it) starts the next one, Tab moves the item a
-- level in and Shift-Tab a level out, with the items under it. Enter in an empty item
-- moves it out, or at the outermost level ends the list. Items are lines with a bullet,
-- a number or a box ("[-] to do"), not those in code or a formula.
--
-- And blocks: Enter after a >> tag (and o on it) adds its <<, with a line in between to
-- write on, unless it has one.
--
-- Markdown has no levels, only indents: an item is in the one above it if it starts at
-- or after that one's text ("1. " needs three spaces, "- " two). So a change moves the
-- lines after it too when they need it, and numbers that counted on from the one before
-- still do. Others (exercises 3, 7, 12) stay.
--
-- The keys are nvim's own when they're not for a list, or whatever they were mapped to
-- before (nvim-autopairs' Enter). Snippets have them first. Tab in an item moves it with
-- blink.cmp's popup open too, since that opens at every word; only an @name takes it.

local M = {}

local BULLET, NUMBER, BOX = "bullet", "number", "box"

local function width(space) return vim.fn.strdisplaywidth(space) end

-- The line as an item, nil if it isn't one: { kind, indent, mark, number, delimiter, box,
-- content, start }. indent and content are columns, where it and its text start; box is a
-- box after the bullet with its space; start is the text's byte (from 0).
local function parse(line)
  local space, rest = line:match("^(%s*)(.*)$")
  local item = { indent = width(space) }
  if rest:match("^%[[x%-]%]%s") then
    item.kind, item.mark, item.box = BOX, "", rest:sub(1, 4)
    -- (what's in it goes two in: four would be code to markdown)
    item.content, item.start = item.indent + 2, #space + 4
    return item
  end
  local bare = rest:gsub("%s", "")
  if bare:match("^%-%-%-+$") or bare:match("^%*%*%*+$") then return end -- (a line across)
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

-- The items of the list around the row, in order, each with its row, the last row of its
-- text, the item it's in (parent), and whether its number is one more than the item
-- before's or the same (follows: "next", "same"), the one on the row fresh left out.
local function list_around(buf, row, fresh)
  local scan = require("notedown.blocks").scan(buf)
  local lines = scan.lines
  -- Whether the list can't go on over the row: a tag, a heading, or text that starts a
  -- paragraph at the margin.
  local function ends(r)
    local line = lines[r + 1]
    if not line or scan.fenced[r] or scan.verbatim[r] or line:match("^#+%s") then return true end
    return line:match("^%S") and not parse(line) and not (lines[r] or ""):find("%S")
  end
  local first, last = row, row
  while first > 0 and not ends(first - 1) do first = first - 1 end
  while not ends(last + 1) do last = last + 1 end

  local items, open, before = {}, {}, {}
  for r = first, last do
    local item = parse(lines[r + 1])
    if item then
      while #open > 0 and item.indent < open[#open].content do open[#open] = nil end
      local parent = open[#open]
      item.row, item.last, item.parent = r, r, parent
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
  return items, lines
end

-- Write the items as their parents now have them; moved is the one that was moved or is
-- new. The cursor stays on its text.
local function write(buf, items, lines, moved)
  local cursor = vim.api.nvim_win_get_cursor(0)
  local before = {} -- by parent, its last item so far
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
      vim.api.nvim_buf_set_text(buf, item.row, 0, item.row, space + #item.mark, { head })
      if cursor[1] == item.row + 1 then cursor[2] = math.max(cursor[2] + #head - space - #item.mark, 0) end
    end
    local by = item.to_content - item.content
    for r = item.row + 1, by ~= 0 and item.last or item.row do
      local indented = lines[r + 1]:match("^%s+")
      if indented and lines[r + 1]:find("%S") then
        vim.api.nvim_buf_set_text(buf, r, 0, r, #indented, { (" "):rep(math.max(width(indented) + by, 0)) })
      end
    end
  end
  vim.api.nvim_win_set_cursor(0, cursor)
end

-- The item takes the bullet or number of one it's now beside. (mark is what its line has
-- now, to_mark what it gets.)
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

-- Move the cursor's item a level in (1), into the item before it, or out (-1), where the
-- items after it that were beside it are then in it.
function M.move(by)
  local buf, row = vim.api.nvim_get_current_buf(), vim.api.nvim_win_get_cursor(0)[1] - 1
  local items, lines = list_around(buf, row)
  local at, item = find(items, row)
  if not item then return end
  if by > 0 then
    local into, beside
    for i = 1, at - 1 do
      if items[i].parent == item.parent then into, beside = items[i], nil
      elseif items[i].parent == into then beside = items[i] end
    end
    if not into then return end -- (the first has nothing to go in)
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
  write(buf, items, lines, item)
end

-- After a new item was typed on the cursor's line: the numbers after it, the items that are
-- now in it, and no spaces left where the line was split.
function M.added()
  local buf, cursor = vim.api.nvim_get_current_buf(), vim.api.nvim_win_get_cursor(0)
  local row = cursor[1] - 1
  local above, line = unpack(vim.api.nvim_buf_get_lines(buf, row - 1, row + 1, false))
  local item = parse(above)
  local kept = math.max(#above:gsub("%s+$", ""), item and item.start or 0)
  if kept < #above then vim.api.nvim_buf_set_text(buf, row - 1, kept, row - 1, #above, {}) end
  local space = #line:sub(cursor[2] + 1):match("^%s*")
  if space > 0 then vim.api.nvim_buf_set_text(buf, row, cursor[2], row, cursor[2] + space, {}) end

  local items, lines = list_around(buf, row, row)
  local at, new = find(items, row)
  if not new then return end
  for i, other in ipairs(items) do
    if i ~= at and other.parent == new.parent and other.follows == "same" then new.same = true end
  end
  write(buf, items, lines, new)
end

-- End the list at the cursor's empty item: a blank line, with one more before and after it
-- if there's text there, or what's typed next would be part of that.
function M.finish()
  local buf, row = vim.api.nvim_get_current_buf(), vim.api.nvim_win_get_cursor(0)[1] - 1
  local scan = require("notedown.blocks").scan(buf)
  local function text(r) return (scan.lines[r + 1] or ""):find("%S") and not scan.fenced[r] and not scan.verbatim[r] end
  local above, below = text(row - 1), text(row + 1)
  local new = { "" }
  if above then new[#new + 1] = "" end
  if below then new[#new + 1] = "" end
  vim.api.nvim_buf_set_lines(buf, row, row + 1, false, new)
  vim.api.nvim_win_set_cursor(0, { row + (above and 2 or 1), 0 })
end

local function codes(keys) return vim.api.nvim_replace_termcodes(keys, true, true, true) end

-- Type the keys, without their mappings, before any others waiting.
local function feed(keys) vim.api.nvim_feedkeys(keys, "in", false) end

-- The keys' commands, and what Tab and Shift-Tab were in a buffer before: { [key] = map }.
local CALLS = {
  ["<CR>"] = "<Cmd>lua require('notedown.lists').enter()<CR>",
  ["<Tab>"] = "<Cmd>lua require('notedown.lists').tab(1)<CR>",
  ["<S-Tab>"] = "<Cmd>lua require('notedown.lists').tab(-1)<CR>",
}
local INDENT = "<Cmd>lua require('notedown.indent').line()<CR>"
local earlier = {}

-- What the key does without notedown: the buffer's mapping from before, or the global one,
-- or the key.
local function otherwise(key)
  local maps = vim.api.nvim_get_keymap("i")
  local before = (earlier[vim.api.nvim_get_current_buf()] or {})[key]
  if before then table.insert(maps, 1, before) end
  for _, map in ipairs(maps) do
    if codes(map.lhs) == codes(key) then
      if map.expr ~= 1 and map.callback then return map.callback() end
      local out = map.expr ~= 1 and codes(map.rhs or "") or map.callback and map.callback() or map.rhs and vim.api.nvim_eval(map.rhs)
      if map.expr == 1 and map.replace_keycodes == 1 then out = codes(out or "") end
      -- (blink.cmp's passes on to the mapping it found: this one)
      if out ~= codes(CALLS[key]) then
        -- (as below: nvim-autopairs' Enter leaves abbreviations as typed)
        if key == "<CR>" and map.expr == 1 and vim.fn.pumvisible() == 0 then out = codes("<C-]>") .. (out or "") end
        return vim.api.nvim_feedkeys(out or "", map.noremap == 1 and "in" or "im", false)
      end
    end
  end
  -- (Ctrl-]: an abbreviation is put in full first, which a mapping's keys don't do)
  feed(codes(key == "<CR>" and "<C-]><CR>" or key))
end

local function in_snippet(direction)
  local blink = package.loaded["blink.cmp"]
  return vim.snippet and vim.snippet.active({ direction = direction })
    or blink and blink.snippet_active and blink.snippet_active({ direction = direction })
end

-- The keys that type an item after this one, on a new line. The keys, and not a change to
-- the text, so . repeats them.
local function next_item(item, items)
  local mark = item.mark
  if item.number then
    local same = item.follows == "same"
    for _, other in ipairs(items) do
      same = same or other.parent == item.parent and other.follows == "same"
    end
    mark = item.number + (same and 0 or 1) .. item.delimiter
  end
  -- (0 Ctrl-D: whatever indent nvim gave the line, none)
  return codes("0<C-d>") .. (" "):rep(item.indent) .. mark .. (mark ~= "" and " " or "")
    .. (item.box and "[-] " or "") .. codes("<Cmd>lua require('notedown.lists').added()<CR>")
end

-- The cursor's item, its list's items, the cursor's byte, and whether the item is empty.
local function here()
  local buf, cursor = vim.api.nvim_get_current_buf(), vim.api.nvim_win_get_cursor(0)
  local row = cursor[1] - 1
  local scan = require("notedown.blocks").scan(buf)
  if scan.fenced[row] or scan.verbatim[row] or not parse(scan.lines[row + 1] or "") then return end
  local items, lines = list_around(buf, row)
  local _, item = find(items, row)
  return item, items, cursor[2], not lines[row + 1]:find("%S", item.start + 1)
end

-- Whether the cursor's line is a >> tag with no <<, and the cursor's after it (or anywhere).
local function at_tag(anywhere)
  local row, col = unpack(vim.api.nvim_win_get_cursor(0))
  local line = vim.api.nvim_get_current_line()
  return line:find("^%s*>>") and (anywhere or not line:find("%S", col + 1))
    and require("notedown.blocks").unclosed(0, row - 1)
end

-- Close the tag on the cursor's line, with the cursor on a line in between.
local function close_tag()
  local row = vim.api.nvim_win_get_cursor(0)[1]
  local indent = vim.api.nvim_get_current_line():match("^%s*")
  vim.api.nvim_buf_set_lines(0, row, row, false, { indent, indent .. "<<" })
  vim.api.nvim_win_set_cursor(0, { row + 1, #indent })
end

-- A << typed by hand on the cursor's line, over the one that was added under it: take that away.
local function typed_close()
  local row = vim.api.nvim_win_get_cursor(0)[1]
  local lines = vim.api.nvim_buf_get_lines(0, row - 1, row + 1, false)
  if not (lines[1]:find("^%s*<<%s*$") and lines[2] and lines[2]:find("^%s*<<%s*$")) then return end
  local ours = false
  for _, block in ipairs(require("notedown.blocks").scan(0).blocks) do
    if block.last == row then return end -- (another block's)
    ours = ours or block.last == row - 1
  end
  if ours then vim.api.nvim_buf_set_lines(0, row, row + 1, false, {}) end
end

function M.enter()
  if vim.fn.pumvisible() == 0 then typed_close() end
  if vim.fn.pumvisible() == 0 and at_tag() then return close_tag() end
  if vim.fn.pumvisible() == 0 and require("notedown.indent").here() then
    -- (nvim doesn't say the text changed until it's done with what's typed)
    require("notedown.indent").again(true)
    feed(codes(INDENT)) -- (after the line, which goes in before it)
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
  local name = item and vim.api.nvim_get_current_line():sub(1, col):find("@%S*$")
  if not item or name or vim.fn.pumvisible() == 1 or in_snippet(by) then
    return otherwise(by > 0 and "<Tab>" or "<S-Tab>")
  end
  local blink = package.loaded["blink.cmp"]
  if blink then blink.hide() end
  M.move(by)
end

local function open_below()
  if at_tag(true) then return "A" .. codes(CALLS["<CR>"]) end
  if require("notedown.indent").here() then return "o" .. codes(INDENT) end
  local item, items, _, empty = here()
  if not item or empty then return "o" end
  return "o" .. next_item(item, items)
end

function M.attach(buf)
  -- (<Cmd>, not expr: nvim works those out while the letter before is still on its way)
  local function insert(key, desc) vim.keymap.set("i", key, CALLS[key], { buffer = buf, desc = desc }) end
  local function tabs()
    insert("<Tab>", "List item a level in, or a tab")
    insert("<S-Tab>", "List item a level out")
  end
  insert("<CR>", "Next list item, or a new line")
  tabs()
  -- blink.cmp maps the keys in each buffer when insert mode starts: put these over its.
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
  vim.keymap.set("n", "O", function() return require("notedown.indent").here() and "O" .. codes(INDENT) or "O" end,
    { buffer = buf, expr = true, replace_keycodes = false, desc = "A new line above" })
  require("notedown.indent").attach(buf)
end

return M
