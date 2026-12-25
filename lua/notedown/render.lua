-- Draws notes. Collects the marks (extmarks) from markdown.lua, block_marks.lua, links.lua,
-- tables.lua and the other parts of the format, and puts them in the buffer. Marks are
-- worked out again when the text or the window's width changes, not when the cursor
-- moves.
--
-- A mark is { row, col, typed, opts, instead, when }:
--
--   opts     for nvim_buf_set_extmark
--   typed    whether it's hidden while the cursor is on its lines, so that they show as
--            typed. Marks that only add color stay. Can also be other rows, as
--            { first, last }, or "insert" to only hide it in insert mode.
--   instead  optional function(row) that returns marks to show while it's hidden
--   when     optional function that returns whether to show it, depending on the folds
--
-- Some lines have a different height as typed, such as images. To keep the page from
-- jumping as the cursor moves past them, they stay rendered ("held") until the cursor
-- has been there for REST ms. Editing or selecting shows their text immediately. In
-- normal mode, folded lines (folds.lua) stay rendered.
--
-- In insert mode, the block being edited shows as typed: the "zone". It's the >> block
-- or fence around the cursor, or else the lines up to the next blank ones. It's set
-- when insert mode starts and grows as you type, so nothing changes mid-sentence.
-- Moving the cursor out of it starts a new one. Background colors and highlights stay.
--
-- Notes aren't rendered in visual mode, in diffs, or when scrolled sideways.

local folds = require("notedown.folds")
local images = require("notedown.images")

local M = {}

local ns = vim.api.nvim_create_namespace("notedown")

-- Modes in which notes are rendered, by the first letter of mode(true): normal,
-- command-line, terminal, insert and replace.
local MODES = { n = true, c = true, t = true, i = true, R = true }
-- Modes for typing, which have a zone.
local TYPING = { i = true, R = true }

-- How often to render while changes keep coming, in ms: normally, and while typing. The
-- first change is rendered immediately, and marks move with the text in between.
local DEBOUNCE, DEBOUNCE_TYPING = 100, 300

-- How long the cursor has to stay on a held line before its text shows (ms). This is
-- longer than the time between two presses of j.
local REST = 300

-- For the zone: an extmark over its lines, which grows when text is added at either
-- end.
local zone_ns = vim.api.nvim_create_namespace("notedown.zone")

-- Window options while a note is rendered. Otherwise, they have the global value from
-- when the first note was opened.
local WINDOW = {
  -- Hide concealed text completely, except on the cursor's line.
  conceallevel = 3,
  concealcursor = "",
  -- Wrap between words.
  linebreak = true,
  -- Indent wrapped list items and quotes to line up with their text, using
  -- 'formatlistpat' (see list_pattern in block_marks.lua).
  breakindent = true,
  breakindentopt = "list:-1",
}
local defaults = {}

-- Whether notes are rendered at all. :Notedown toggles it.
M.enabled = true

-- State by buffer:
--
--   marks, rows   all marks, and the typed ones by row
--   shown         whether the marks are in the buffer
--   hidden        the marks hidden for the cursor
--   instead       the marks shown in place of those
--   whens         the marks that have `when`
--   tick, width, widest, height  what the marks were made for
--   unfinished    { first, last } rows to draw again when they're no longer being edited
--   everywhere    true in reading mode: the cursor's line is rendered too
--   held, folded  the same, while the cursor is on a held or folded line
--   raw           true in raw mode: nothing is rendered
--   zone          the zone's extmark
--   step          the cursor's last line and column, for step_over
--   line          the cursor's line at the last draw
--   rest          the timer that ends `held`
--   timer, pending, scheduled  for limiting how often we render
--   again         function that makes all marks again
--   drawn         optional function to call after drawing
local buffers = {}

local function show(buf, mark)
  if mark.id then return end
  if not mark.placed then
    local blocks = require("notedown.blocks")
    mark.col, mark.opts = blocks.place(blocks.scan(buf), mark.row, mark.col, mark.opts)
    mark.placed = true
  end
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

-- Collects all marks for the buffer. Returns them, the typed ones by row, and { first,
-- last } rows to draw again when they're no longer being edited, if any.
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
  -- Tables and paragraphs with math are drawn as a whole, so they get the marks on
  -- their text.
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
  -- What tables, paragraphs and pieces.lua need to draw math:
  --
  --   columns  the window's width
  --   by_row   the other parts' marks on the rows of tables and of paragraphs with math
  --   editing  the row being typed on in insert mode; math near it isn't drawn yet
  --   near     whether a row is near the window
  --   again    draws the note again
  local view = { buf = buf, scan = scan, add = add, columns = columns, by_row = by_row, editing = editing,
    near = images.near(buf), again = state.again }
  pieces.start(buf)
  require("notedown.markdown").marks(buf, scan, add_text)
  require("notedown.block_marks").marks(buf, scan, add, function(row, color)
    if row == editing or not require("notedown.images.terminal").supported(state.again) then return function() end end
    return pieces.pictures(view, row, columns, color)
  end)
  require("notedown.justify").marks(buf, scan, add)
  require("notedown.typography").marks(scan, add_text)
  require("notedown.footnotes").marks(scan, add_text)
  require("notedown.links").marks(buf, scan, add_text)
  local cited = require("notedown.links").cited(buf, scan)
  if #cited > 0 then
    require("notedown.citations").marks(scan, add, columns, cited,
      require("notedown.images.terminal").supported(state.again) and pieces.pictures(buf, #scan.lines - 1, columns, near, state.again) or function() end)
  end
  require("notedown.theorems").marks(buf, scan, add, columns, in_group)
  local table_typed = tables.marks(view)
  local group_typed = paragraphs.marks(view, groups, in_group)
  return list, rows, table_typed or group_typed
end

-- The first and last row of the block around a row: its >> block or fence, or else the
-- lines up to the next blank line, heading or block. Blank lines and headings are on
-- their own.
local function block_rows(buf, row)
  local scan = require("notedown.blocks").scan(buf)
  local block = scan.block[row]
  if block then return block.first, block.last end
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

-- The rows of the zone. Starts a new one if the cursor's row isn't in the current one.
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

-- The value for 'concealcursor'. When the cursor's line is rendered too, its concealed
-- text has to stay hidden. So do the spaces that autoindent.lua added, or the line would
-- move to the right.
local function concealcursor(buf, state)
  if buf == vim.api.nvim_get_current_buf()
    and require("notedown.blocks").scan(buf).concealed[vim.api.nvim_win_get_cursor(0)[1] - 1] then
    return "nci"
  end
  return (state.everywhere or state.held or state.folded) and "nc" or WINDOW.concealcursor
end

-- Whether the row would change height if it showed as typed: it has an image, or a mark
-- that hides lines.
local function reflows(buf, state, row)
  for _, mark in ipairs(state.rows[row] or {}) do
    if mark.id and (mark.opts.conceal_lines) then return true end
  end
  return images.shown_at(buf, row)
end

-- Holds the cursor's line, if its height would change, until the cursor has rested.
-- This runs when the cursor moves, before Neovim redraws, since setting 'concealcursor'
-- later would make the text flash.
local function hold(buf, state)
  local mode = vim.fn.mode(true):sub(1, 1)
  if mode == "c" then return end -- the cursor stays where it was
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
  state.held, state.folded = held, folded
  if moving and state.shown then set_option(0, "concealcursor", concealcursor(buf, state)) end
end

-- gj and gk (often mapped to j and k) move through a long line one window width at a
-- time. If the line is hidden, nothing seems to happen, so move on to the next line. We
-- recognize these keys because they change the cursor's column by exactly that width.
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

-- Puts the marks in the buffer, which is shown in `win`.
local function draw_marks(buf, win, state)
  local mode = vim.fn.mode(true):sub(1, 1)
  local rendered = M.enabled
    and not state.raw
    -- The mode is the current window's.
    and (MODES[mode] or buf ~= vim.api.nvim_get_current_buf())
    and vim.api.nvim_win_call(win, vim.fn.winsaveview).leftcol == 0
    and not vim.wo[win].diff
  for _, w in ipairs(vim.fn.win_findbuf(buf)) do
    for name, value in pairs(WINDOW) do
      if not rendered then
        value = defaults[name]
      elseif name == "concealcursor" then
        value = concealcursor(buf, state)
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
  local height = require("notedown.window").height(buf)
  local editing = typing and buf == vim.api.nvim_get_current_buf() and vim.api.nvim_win_get_cursor(win)[1] - 1 or nil
  local typed = state.unfinished
  local finished = typed and not (editing and editing >= typed.first and editing <= typed.last)
  -- A centered table moves to the left as soon as it's edited.
  local entered = editing and not (typed and not finished)
    and select(2, require("notedown.tables").find(require("notedown.blocks").scan(buf)))[editing]
  local moves = entered and entered.center
  local nearer = require("notedown.pieces").keep(buf, images.near(buf))
  if tick ~= state.tick or width ~= state.width or widest ~= state.widest or height ~= state.height or finished or moves or nearer then
    vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
    state.marks, state.rows, state.unfinished = marks(buf, state, width, editing)
    state.tick, state.width, state.widest, state.height = tick, width, widest, height
    state.shown, state.instead = false, nil
  end

  -- In the current buffer, hide the typed marks on the cursor's line, or in insert
  -- mode, in the zone.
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
  return set
end

local function draw_all(buf)
  local state = buffers[buf]
  if not state or not vim.api.nvim_buf_is_valid(buf) then return end
  local win = require("notedown.window").of(buf)
  if not win then return end
  require("notedown.syntax_tree").set_parts(buf)
  folds.update(buf, win)
  local mode = vim.fn.mode(true):sub(1, 1)
  if mode ~= "c" then
    state.folded = mode == "n" and buf == vim.api.nvim_get_current_buf()
      and folds.closed_at(buf, vim.api.nvim_win_get_cursor(win)[1] - 1) ~= nil
  end
  local set = draw_marks(buf, win, state)
  folds.draw(buf, state.shown == true)
  require("notedown.run").draw(buf)
  images.draw(buf)
  -- Some marks depend on whether an image is shown, so update them.
  if not set then return end
  local function closed_at(row) return folds.closed_at(buf, row) end
  for _, mark in ipairs(state.whens) do
    if set[mark] or not mark.when(closed_at) then hide(buf, mark) else show(buf, mark) end
  end
end

-- Whether this is the current buffer and in visual or select mode.
local function selecting(buf)
  return buf == vim.api.nvim_get_current_buf() and vim.fn.mode():find("^[vVsS\22\19]") ~= nil
end

-- Scrolls the window to put the cursor on the given window row, or as close as whole
-- lines allow.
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

-- Draws the buffer. Entering or leaving visual mode changes the height of most of the
-- note, so keep the cursor's line in the same place on the screen.
local function draw(buf)
  local state = buffers[buf]
  if not state or not vim.api.nvim_buf_is_valid(buf) then return end
  local now = selecting(buf)
  local row = now ~= (state.selecting or false) and buf == vim.api.nvim_get_current_buf() and vim.fn.winline() or nil
  state.selecting = now
  draw_all(buf)
  if row then cursor_to(row) end
  -- The cursor's line at the last draw, which is rendered now.
  local left = state.line
  state.line = buf == vim.api.nvim_get_current_buf() and vim.fn.line(".") or nil
  if left and left ~= state.line then require("notedown.window").line_changed(buf, left) end
  require("notedown.width").check()
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do require("notedown.window").fix_top(win, "drawn") end
  if state.drawn then state.drawn() end
end

-- Draws the buffer immediately.
M.now = draw

-- Draws the buffer when Neovim is done with its current work. Several calls before then
-- only draw it once.
local function schedule(buf, state)
  if state.scheduled then return end
  state.scheduled = true
  local function now()
    state.scheduled = false
    draw(buf)
  end
  vim.schedule(function()
    -- While typing, parse the note in small steps between keys, then draw it.
    local typing = vim.api.nvim_buf_is_valid(buf) and TYPING[vim.fn.mode(true):sub(1, 1)]
      and vim.api.nvim_buf_get_changedtick(buf) ~= state.tick
    -- Not in raw mode, where nothing is drawn.
    if not typing or state.raw then return now() end
    require("notedown.syntax_tree").set_parts(buf)
    local parser = vim.treesitter.get_parser(require("notedown.syntax_tree").flat(buf), "notedown", { error = false })
    if not parser then return now() end
    parser:parse(true, now)
  end)
end

-- Draws the buffer soon. Changes to the text are limited by DEBOUNCE, but cursor
-- movements and mode changes aren't.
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

local function detach(buf)
  local state = buffers[buf]
  if not state then return end
  buffers[buf] = nil
  images.detach(buf)
  folds.detach(buf)
  state.timer:close()
  state.rest:close()
  if vim.api.nvim_buf_is_valid(buf) then vim.api.nvim_clear_autocmds({ group = group, buffer = buf }) end
end

function M.attached(buf) return buffers[buf] ~= nil end

-- Stops rendering a buffer whose filetype has changed, and gives its windows their own options
-- again.
function M.detach(buf)
  detach(buf)
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    for name in pairs(WINDOW) do set_option(win, name, defaults[name]) end
    folds.reset(win)
  end
end

-- Starts rendering the buffer, and returns whether it does.
function M.attach(buf)
  if buffers[buf] then
    M.request(buf)
    return true
  end
  if not vim.api.nvim_buf_is_valid(buf) or not require("notedown.window").is_note(buf) then
    return false
  end
  buffers[buf] = { marks = {}, rows = {}, timer = assert(vim.uv.new_timer()), rest = assert(vim.uv.new_timer()) }
  -- Called when math in a table or paragraph is ready.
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
  -- A linked file may have been created or deleted.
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
  -- Not if it's loaded again right away, by :edit.
  vim.api.nvim_create_autocmd("BufUnload", {
    group = group,
    buffer = buf,
    callback = vim.schedule_wrap(function()
      if not vim.api.nvim_buf_is_loaded(buf) then detach(buf) end
    end),
  })
  M.request(buf)
  return true
end

-- Draws all notes again, after a change of settings, or only one.
function M.again(only)
  for buf, state in pairs(only and { [only] = buffers[only] } or buffers) do
    state.tick = nil
    if vim.api.nvim_buf_is_loaded(buf) then M.request(buf) end
  end
end

-- Removes all marks and draws the buffer again.
function M.clear(buf)
  local state = buffers[buf]
  if not state then return end
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  state.marks, state.rows, state.hidden, state.instead, state.whens = {}, {}, nil, nil, {}
  state.tick = nil
  M.request(buf)
end

-- For reading mode: whether to render the cursor's line too.
function M.everywhere(buf, on)
  local state = buffers[buf]
  if not state then return end
  state.everywhere = on
  M.request(buf)
end

-- Sets a function to call each time the buffer has been drawn.
function M.drawn(buf, fn)
  if buffers[buf] then buffers[buf].drawn = fn end
end

-- Tells step_over that the cursor was moved by us, not by gj or gk.
function M.stepped(buf)
  if buffers[buf] then buffers[buf].step = nil end
end

-- Whether the cursor's line is rendered too: in reading mode, or while it's held or
-- folded.
function M.renders_cursor(buf)
  local state = buffers[buf]
  return state ~= nil and (state.everywhere or state.held or state.folded) == true
end

-- For raw mode: whether to show everything as typed.
function M.raw(buf, on)
  local state = buffers[buf]
  if not state then return end
  state.raw = on
  M.request(buf)
end

-- Whether the buffer is shown rendered, as of the last draw. Not when rendering is off, or
-- in raw or visual mode, a diff, or a window scrolled sideways.
function M.shows(buf) return buffers[buf] ~= nil and buffers[buf].shown == true end

function M.toggle()
  M.enabled = not M.enabled
  for buf in pairs(buffers) do M.request(buf) end
end

function M.setup()
  for name in pairs(WINDOW) do defaults[name] = vim.go[name] end
  -- Draw images that come near the window.
  vim.api.nvim_create_autocmd("WinScrolled", {
    group = group,
    callback = function()
      for win, by in pairs(vim.v.event) do
        win = tonumber(win)
        local buf = win and vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win)
        if buf and buffers[buf] then
          local up = by.topline < 0 or by.topline == 0 and by.topfill > 0
          local window = require("notedown.window")
          window.fix_top(win, up and "up" or "down")
          window.scrolled(win)
          M.request(buf)
        end
      end
    end,
  })
  -- A note can also be in a window of another tab with a different size, so draw it for
  -- this one.
  vim.api.nvim_create_autocmd("TabEnter", {
    group = group,
    callback = function()
      for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do M.request(vim.api.nvim_win_get_buf(win)) end
    end,
  })
  -- Pictures are looked for in the note's folder and the current one.
  vim.api.nvim_create_autocmd({ "BufFilePost", "DirChanged" }, {
    group = group,
    callback = function()
      for buf in pairs(buffers) do M.request(buf) end
    end,
  })
  -- The width of a window decides where lines wrap, and how wide some marks are.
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
