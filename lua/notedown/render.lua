-- Drawing notes. Each note gets marks (extmarks) from every part of
-- the format: markdown.lua, blocks.lua, justify.lua, typography.lua,
-- footnotes.lua, links.lua, tables.lua and paragraphs.lua. They are worked out again after a change, or when the window's width changes,
-- and kept while the cursor moves.
--
-- A mark is { row, col, typed, opts }: opts is what nvim_buf_set_extmark
-- takes, and typed marks give way while the cursor is on their lines, so the
-- line under the cursor shows as typed. Marks that only color (a note block's
-- tint, a ==highlight==) aren't typed and stay. typed can also be the rows a
-- mark gives way on, as { first, last }, if they aren't its own, or "insert" for
-- one that only does in insert mode, when its text may be changing. A mark can have
-- instead: what gives the marks to show while it gives way to the cursor, for
-- the cursor's row. And it can have when: whether it shows, by which rows are folded,
-- for one that belongs to a row beside its own.
--
-- Some lines take more or fewer rows as typed than rendered: an image's, and
-- the << of a callout or code. What's below them moves when they give way, so to
-- keep moving through a note smooth, they stay rendered (held) until the cursor
-- has rested on them for REST. Typing, a change or a selection shows their text
-- at once. A folded line (folds.lua) stays rendered in normal mode.
--
-- In insert mode the block being edited shows as typed, and the rest of the
-- note stays rendered: the editing zone. It's the >> block or fence the cursor
-- is in, or else the lines around it up to blank lines (a paragraph, a list),
-- worked out when insert mode starts. It only grows while you type (lines added
-- at its edges are in it), so nothing around you changes from rendered to typed
-- mid-sentence; moving the cursor out of it starts a new one where it lands.
-- Its colors (a callout's tint, ==highlights==) stay.
--
-- Notes show rendered in normal, command-line, terminal, insert and replace
-- mode, and as typed in visual mode (images too: it looks as raw mode does), in diff
-- windows and when scrolled sideways.

local folds = require("notedown.folds")
local images = require("notedown.images")

local M = {}

local ns = vim.api.nvim_create_namespace("notedown")

-- Modes that show a note rendered, by the first letter of mode(true): normal
-- (and operator-pending), command-line, terminal, insert and replace.
local MODES = { n = true, c = true, t = true, i = true, R = true }
-- Modes that type, and so have an editing zone.
local TYPING = { i = true, R = true }

-- After a change: render at once, then at most once per this many ms while
-- changes keep coming, and while typing in insert mode at most once per
-- DEBOUNCE_TYPING (marks move with the text in between).
local DEBOUNCE, DEBOUNCE_TYPING = 100, 300

-- How long, in ms, the cursor rests on a held line before its text shows: longer
-- than between two presses of j, short enough not to wait for.
local REST = 300

-- The editing zone's extent, as an extmark from its first line to the end of
-- its last, which widens as text is put in at either end.
local zone_ns = vim.api.nvim_create_namespace("notedown.zone")

-- Window options while a note shows rendered. Otherwise each goes back to
-- its global value from when notedown started.
local WINDOW = {
  -- concealed text completely hidden, on the cursor line too (where its marks
  -- give way instead)
  conceallevel = 3,
  concealcursor = "",
  -- wrap between words, not inside them
  linebreak = true,
  -- a wrapped list item or quote continues under its text, as far in as
  -- 'formatlistpat' matches (blocks.lua, list_pattern)
  breakindent = true,
  breakindentopt = "list:-1",
}
local defaults = {}

-- Whether notes render at all (:Notedown toggles it).
M.enabled = true

-- By buffer: { marks, rows, hidden, shown, tick, width, timer, pending,
-- scheduled, everywhere, held, folded, rest, raw, zone, instead, step, unfinished, again }. rows has the typed marks on each row; hidden, the ones
-- given way for the cursor; shown, whether the rest are placed. tick and width
-- are what the marks were worked out for. everywhere is reading mode's (no line
-- shows as typed); held is the same while the cursor passes over a line
-- that would move the ones below it, and rest the timer that ends it; folded, while
-- it's on a folded one. raw is raw reading mode's (nothing rendered). zone is the editing zone's extmark, in insert mode.
local buffers = {}

local function show(buf, mark)
  if mark.id then return end
  mark.opts.strict = false
  local ok, id = pcall(vim.api.nvim_buf_set_extmark, buf, ns, mark.row, mark.col, mark.opts)
  if ok then
    mark.id = id
  else
    vim.notify_once("notedown: could not draw a mark (" .. id .. ")", vim.log.levels.ERROR)
  end
end

local function hide(buf, mark)
  if not mark.id then return end
  vim.api.nvim_buf_del_extmark(buf, ns, mark.id)
  mark.id = nil
end

-- Every part's marks for the buffer, and the typed ones by row; and the rows
-- { first, last } to draw again once they're not being typed on, if there are any.
local function marks(buf, state, columns, editing)
  local list, rows = {}, {}
  local function add(row, col, typed, opts, instead, when)
    local mark = { row = row, col = col, typed = typed, opts = opts, instead = instead, when = when }
    list[#list + 1] = mark
    if typed then
      local first, last = row, opts.end_row or row
      if type(typed) == "table" then first, last = typed[1], typed[2] end
      for r = first, last do
        rows[r] = rows[r] or {}
        table.insert(rows[r], mark)
      end
    end
  end
  local scan = require("notedown.blocks").scan(buf)
  -- Tables, and paragraphs with math, are drawn whole, with what these have for them.
  local tables, paragraphs, pieces = require("notedown.tables"), require("notedown.paragraphs"), require("notedown.pieces")
  local _, in_table = tables.find(scan)
  local groups, in_group = paragraphs.find(buf, scan, columns, state.again)
  local by_row = {}
  local function add_text(row, col, typed, opts)
    if in_table[row] or in_group[row] then
      by_row[row] = by_row[row] or {}
      table.insert(by_row[row], { col = col, typed = typed, opts = opts })
      if typed then return end
    end
    add(row, col, typed, opts)
  end
  local near = images.near(buf)
  pieces.start(buf)
  require("notedown.markdown").marks(buf, scan, add_text)
  require("notedown.blocks").marks(buf, scan, add, function(row, color)
    if row == editing or not require("notedown.images.terminal").supported(state.again) then return function() end end
    return pieces.pictures(buf, row, columns, near, state.again, color)
  end)
  require("notedown.justify").marks(buf, scan, add)
  require("notedown.typography").marks(scan, add_text)
  require("notedown.footnotes").marks(scan, add_text)
  require("notedown.links").marks(buf, scan, add_text)
  require("notedown.theorems").marks(buf, scan, add, columns, in_group)
  local table_typed = tables.marks(buf, scan, add, columns, by_row, editing, near, state.again)
  local group_typed = paragraphs.marks(buf, scan, add, columns, groups, in_group, by_row, editing, near, state.again)
  return list, rows, table_typed or group_typed
end

-- The rows of the block the row is in: its >> block or fence, else the lines
-- around it up to blank lines, headings and blocks; a blank line or a heading
-- on its own.
local function block_rows(buf, row)
  local scan = require("notedown.blocks").scan(buf)
  for _, block in ipairs(scan.blocks) do
    if row >= block.first and row <= block.last then return block.first, block.last end
  end
  local lines = scan.lines
  local function joins(r)
    local line = lines[r + 1]
    return line and line:find("%S") and not line:find("^#+%s") and not scan.block[r]
      and (scan.fenced[r] or false) == (scan.fenced[row] or false)
  end
  if not joins(row) then return row, row end
  local first, last = row, row
  while first > 0 and joins(first - 1) do first = first - 1 end
  while joins(last + 1) do last = last + 1 end
  return first, last
end

-- The rows that show as typed in insert mode, made or kept for the cursor's
-- row (see the top of this file).
local function zone(buf, state, row)
  if state.zone then
    local mark = vim.api.nvim_buf_get_extmark_by_id(buf, zone_ns, state.zone, { details = true })
    if mark[1] and row >= mark[1] and row <= mark[3].end_row then return mark[1], mark[3].end_row end
  end
  local first, last = block_rows(buf, row)
  vim.api.nvim_buf_clear_namespace(buf, zone_ns, 0, -1)
  local line = vim.api.nvim_buf_get_lines(buf, last, last + 1, false)[1] or ""
  state.zone = vim.api.nvim_buf_set_extmark(buf, zone_ns, first, 0, {
    end_row = last,
    end_col = #line,
    right_gravity = false,
    end_right_gravity = true,
  })
  return first, last
end

local function set_option(win, name, value)
  if vim.api.nvim_get_option_value(name, { scope = "local", win = win }) ~= value then
    vim.api.nvim_set_option_value(name, value, { scope = "local", win = win })
  end
end

-- 'concealcursor' while rendered: when the cursor's line is rendered too,
-- concealed text stays concealed under the cursor.
local function concealcursor(state)
  return (state.everywhere or state.held or state.folded) and "nc" or WINDOW.concealcursor
end

-- Whether showing the row as typed would add or take away rows: it has an image,
-- or a mark shown that hides lines.
local function reflows(buf, state, row)
  for _, mark in ipairs(state.rows[row] or {}) do
    if mark.id and (mark.opts.conceal_lines) then return true end
  end
  return images.shown_at(buf, row)
end

-- Hold the cursor's line rendered, if it would reflow, until the cursor rests.
-- Called as the cursor moves, before nvim redraws: 'concealcursor' set any later
-- would let the text flash.
local function hold(buf, state)
  local mode = vim.fn.mode(true):sub(1, 1)
  if mode == "c" then return end -- (the cursor stays where it is)
  state.rest:stop()
  local moving = mode == "n" and buf == vim.api.nvim_get_current_buf()
    and vim.api.nvim_buf_get_changedtick(buf) == state.tick
  local row = moving and vim.api.nvim_win_get_cursor(0)[1] - 1
  local held = moving and state.shown == true and not state.everywhere and reflows(buf, state, row)
  local folded = moving and folds.closed_at(buf, row) ~= nil
  if held then
    state.rest:start(REST, 0, vim.schedule_wrap(function()
      if buffers[buf] ~= state then return end
      state.held = false
      M.request(buf)
    end))
  end
  if held ~= (state.held or false) or folded ~= (state.folded or false) then
    state.held, state.folded = held, folded
    if moving then set_option(0, "concealcursor", concealcursor(state)) end
  end
end

-- gj and gk (which j and k often are) go down a long line a window's width at a
-- time. On one that's hidden (hidden.lua, images/layout.lua), nothing would seem to
-- happen: go on to the line after it, or before. Those two are told by the column
-- the cursor keeps to, which they change by just that width.
local function step_over(buf, state)
  if vim.fn.mode(true) ~= "n" or buf ~= vim.api.nvim_get_current_buf() then
    state.step = nil
    return
  end
  local view, last = vim.fn.winsaveview(), state.step
  state.step = { view.lnum, view.curswant }
  if not last or last[1] ~= view.lnum or not (state.everywhere or state.held) then return end
  local moved = view.curswant - last[2]
  if math.abs(moved) ~= state.width then return end
  local hidden = images.hidden_at(buf, view.lnum - 1)
  for _, mark in ipairs(state.rows[view.lnum - 1] or {}) do
    hidden = hidden or mark.id and mark.opts.conceal_lines
  end
  local line = view.lnum + (moved > 0 and 1 or -1)
  if not hidden or line < 1 or line > vim.api.nvim_buf_line_count(buf) then return end
  local column = view.curswant % state.width
  vim.api.nvim_win_set_cursor(0, { line, math.max(0, vim.fn.virtcol2col(0, line, column + 1) - 1) })
  vim.fn.winrestview({ curswant = column })
  state.step = { line, column }
end

-- Draw the marks, for the buffer shown in win.
local function draw_marks(buf, win, state)
  local mode = vim.fn.mode(true):sub(1, 1)
  local rendered = M.enabled
    and not state.raw
    and MODES[mode]
    and vim.api.nvim_win_call(win, vim.fn.winsaveview).leftcol == 0
    and not vim.wo[win].diff
  for _, w in ipairs(vim.fn.win_findbuf(buf)) do
    for name, value in pairs(WINDOW) do
      if not rendered then
        value = defaults[name]
      elseif name == "concealcursor" then
        value = concealcursor(state)
      end
      set_option(w, name, value)
    end
  end

  local typing = rendered and TYPING[mode] and not state.everywhere
  if not typing and state.zone then
    vim.api.nvim_buf_clear_namespace(buf, zone_ns, 0, -1)
    state.zone = nil
  end

  if not rendered then
    vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
    for _, mark in ipairs(state.marks) do mark.id = nil end
    state.shown, state.instead = false, nil
    return
  end

  local tick = vim.api.nvim_buf_get_changedtick(buf)
  local width, widest = require("notedown.window").columns(buf)
  local editing = typing and buf == vim.api.nvim_get_current_buf() and vim.api.nvim_win_get_cursor(win)[1] - 1 or nil
  local typed = state.unfinished
  local finished = typed and not (editing and editing >= typed.first and editing <= typed.last)
  local nearer = require("notedown.pieces").keep(buf, images.near(buf))
  if tick ~= state.tick or width ~= state.width or widest ~= state.widest or finished or nearer then
    vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
    state.marks, state.rows, state.unfinished = marks(buf, state, width, editing)
    state.tick, state.width, state.widest, state.shown, state.instead = tick, width, widest, false, nil
  end

  -- The typed marks on the cursor's line, or in insert mode its editing zone,
  -- in the buffer you're in, give way.
  local hidden, set = {}, {}
  if not M.renders_cursor(buf) and buf == vim.api.nvim_get_current_buf() then
    local row = vim.api.nvim_win_get_cursor(win)[1] - 1
    local first, last = row, row
    if typing then first, last = zone(buf, state, row) end
    for r = first, last do
      for _, mark in ipairs(state.rows[r] or {}) do
        if not set[mark] and (typing or mark.typed ~= "insert") then
          set[mark] = true
          hidden[#hidden + 1] = mark
        end
      end
    end
  end
  local whens = {}
  if not state.shown then
    for _, mark in ipairs(state.marks) do
      if not set[mark] then show(buf, mark) end
      if mark.when then whens[#whens + 1] = mark end
    end
    state.shown, state.whens = true, whens
  else
    for _, mark in ipairs(state.hidden or {}) do
      if not set[mark] then show(buf, mark) end
    end
  end
  local function closed_at(row) return folds.closed_at(buf, row) end
  for _, mark in ipairs(state.whens) do
    if set[mark] or not mark.when(closed_at) then hide(buf, mark) else show(buf, mark) end
  end
  for _, mark in ipairs(state.instead or {}) do hide(buf, mark) end
  state.instead = {}
  for _, mark in ipairs(hidden) do
    hide(buf, mark)
    if mark.instead and not typing then
      vim.list_extend(state.instead, mark.instead(vim.api.nvim_win_get_cursor(win)[1] - 1))
    end
  end
  for _, mark in ipairs(state.instead) do show(buf, mark) end
  state.hidden = hidden
end

local function draw_all(buf)
  local state = buffers[buf]
  if not state or not vim.api.nvim_buf_is_valid(buf) then return end
  local win = require("notedown.window").of(buf)
  if not win then return end
  folds.update(buf, win)
  local mode = vim.fn.mode(true):sub(1, 1)
  if mode ~= "c" then
    state.folded = mode == "n" and buf == vim.api.nvim_get_current_buf()
      and folds.closed_at(buf, vim.api.nvim_win_get_cursor(win)[1] - 1) ~= nil
  end
  draw_marks(buf, win, state)
  folds.draw(buf, state.shown == true)
  require("notedown.run").draw(buf)
  images.draw(buf, win)
  -- (some marks aren't there while an image is)
  if #(state.whens or {}) > 0 then draw_marks(buf, win, state) end
end

-- Whether it's the buffer you're in, in visual or select mode.
local function selecting(buf)
  return buf == vim.api.nvim_get_current_buf() and vim.fn.mode():find("^[vVsS\22\19]") ~= nil
end

-- Scroll the current window for the cursor to be on the given row of it, or as near as whole
-- lines get.
local function cursor_to(row)
  local by = vim.fn.winline() - row
  if by == 0 then return end
  local cursor, top = vim.fn.line("."), vim.fn.line("w0")
  local function above(line)
    return line < cursor and vim.api.nvim_win_text_height(0, { start_row = line - 1, end_row = cursor - 2 }).all or 0
  end
  local want = above(top) - by
  while top < cursor and above(top) > want do top = top + 1 end
  while top > 1 and above(top - 1) <= want do top = top - 1 end
  vim.fn.winrestview({ topline = top, topfill = 0, skipcol = 0 })
end

-- Starting to select, and being done, changes how high most of the note is: the cursor's line
-- stays where it is on the screen.
local function draw(buf)
  local state = buffers[buf]
  if not state or not vim.api.nvim_buf_is_valid(buf) then return end
  local now = selecting(buf)
  local row = now ~= (state.selecting or false) and buf == vim.api.nvim_get_current_buf() and vim.fn.winline() or nil
  state.selecting = now
  draw_all(buf)
  if row then cursor_to(row) end
end

-- Draw the buffer at once.
M.now = draw

-- Draw the buffer once nvim is done with what it's doing, however many times
-- it's asked for until then.
local function schedule(buf, state)
  if state.scheduled then return end
  state.scheduled = true
  local function now()
    state.scheduled = false
    draw(buf)
  end
  vim.schedule(function()
    -- While typing, the note is parsed a little at a time, in between keys,
    -- and then drawn.
    local typing = vim.api.nvim_buf_is_valid(buf) and TYPING[vim.fn.mode(true):sub(1, 1)]
      and vim.api.nvim_buf_get_changedtick(buf) ~= state.tick
    local parser = typing and vim.treesitter.get_parser(buf, "notedown", { error = false })
    if not parser then return now() end
    parser:parse(true, now)
  end)
end

-- Draw the buffer soon: at once for the cursor moving or the mode changing,
-- debounced for changes to the text.
function M.request(buf)
  local state = buffers[buf]
  if not state then return end
  local changed = vim.api.nvim_buf_get_changedtick(buf) ~= state.tick
  if changed then
    if state.timer:is_active() then
      state.pending = true
      return
    end
    local typing = TYPING[vim.fn.mode(true):sub(1, 1)]
    state.timer:start(typing and DEBOUNCE_TYPING or DEBOUNCE, 0, function()
      if state.pending then
        state.pending = false
        schedule(buf, state)
      end
    end)
  end
  schedule(buf, state)
end

local group = vim.api.nvim_create_augroup("notedown.render", { clear = true })

-- Start rendering the buffer, if it's a note's file: not another buffer
-- with that filetype. Whether it renders.
function M.attach(buf)
  if buffers[buf] then
    M.request(buf)
    return true
  end
  if not vim.api.nvim_buf_is_valid(buf) or vim.bo[buf].filetype ~= "notedown" or vim.bo[buf].buftype ~= "" then
    return false
  end
  buffers[buf] = { marks = {}, rows = {}, timer = assert(vim.uv.new_timer()), rest = assert(vim.uv.new_timer()) }
  -- (math in a table or a paragraph is ready)
  buffers[buf].again = function()
    if not buffers[buf] then return end
    buffers[buf].tick = nil
    M.request(buf)
  end
  folds.attach(buf)
  images.attach(buf, function() M.request(buf) end)
  vim.api.nvim_create_autocmd({ "BufWinEnter", "CursorMovedI", "TextChangedI", "DiffUpdated" }, {
    group = group,
    buffer = buf,
    callback = function() M.request(buf) end,
  })
  vim.api.nvim_create_autocmd({ "CursorMoved", "ModeChanged", "TextChanged", "BufLeave" }, {
    group = group,
    buffer = buf,
    callback = function()
      step_over(buf, buffers[buf])
      hold(buf, buffers[buf])
      images.map_space(buf)
      M.request(buf)
    end,
  })
  -- A file it links to may have been made or deleted meanwhile.
  vim.api.nvim_create_autocmd({ "BufEnter", "FocusGained" }, {
    group = group,
    buffer = buf,
    callback = function()
      local state = buffers[buf]
      if state and state.tick and require("notedown.links").outdated(buf) then
        state.tick = nil
        M.request(buf)
      end
    end,
  })
  vim.api.nvim_create_autocmd("BufWipeout", {
    group = group,
    buffer = buf,
    callback = function()
      local state = buffers[buf]
      buffers[buf] = nil
      images.detach(buf)
      folds.detach(buf)
      if state then
        state.timer:close()
        state.rest:close()
      end
    end,
  })
  M.request(buf)
  return true
end

-- Take the marks away, until the next draw.
function M.clear(buf)
  local state = buffers[buf]
  if not state then return end
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  state.marks, state.rows, state.hidden, state.instead, state.whens = {}, {}, nil, nil, {}
  state.tick = nil
  M.request(buf)
end

-- Reading mode: render the buffer everywhere, the cursor's line included.
function M.everywhere(buf, on)
  local state = buffers[buf]
  if not state then return end
  state.everywhere = on
  M.request(buf)
end

-- The cursor was put where it is: gj and gk aren't to go on from there (step_over).
function M.stepped(buf)
  if buffers[buf] then buffers[buf].step = nil end
end

-- Whether the cursor's line is rendered too: in reading mode, or while its
-- line is held or folded.
function M.renders_cursor(buf)
  local state = buffers[buf]
  return state ~= nil and (state.everywhere or state.held or state.folded) == true
end

-- Raw reading mode: nothing rendered, images included.
function M.raw(buf, on)
  local state = buffers[buf]
  if not state then return end
  state.raw = on
  M.request(buf)
end

-- Whether the buffer's images show (images/): not when rendering is off, in raw mode, or in
-- visual or select mode in it.
function M.shows(buf)
  return M.enabled and not (buffers[buf] and buffers[buf].raw) and not selecting(buf)
end

function M.toggle()
  M.enabled = not M.enabled
  for buf in pairs(buffers) do M.request(buf) end
end

function M.setup()
  for name in pairs(WINDOW) do defaults[name] = vim.o[name] end
  -- Scrolling brings images near the window that aren't drawn yet.
  vim.api.nvim_create_autocmd("WinScrolled", {
    group = group,
    callback = function()
      for win in pairs(vim.v.event) do
        win = tonumber(win)
        if win and vim.api.nvim_win_is_valid(win) then M.request(vim.api.nvim_win_get_buf(win)) end
      end
    end,
  })
  -- A note in another tab page's window too is drawn for this one's.
  vim.api.nvim_create_autocmd("TabEnter", {
    group = group,
    callback = function()
      for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do M.request(vim.api.nvim_win_get_buf(win)) end
    end,
  })
  -- A window changing size changes where lines wrap (justify.lua) and how
  -- wide some marks are.
  vim.api.nvim_create_autocmd("WinResized", {
    group = group,
    callback = function()
      for _, win in ipairs(vim.v.event.windows or {}) do
        if vim.api.nvim_win_is_valid(win) then M.request(vim.api.nvim_win_get_buf(win)) end
      end
    end,
  })
end

return M
