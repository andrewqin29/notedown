-- Smooth scrolling for reading mode, one screen row at a time.
--
-- Normally j jumps over a whole drawing, since it belongs to a single line of text, and
-- 'scrolloff' makes the page jump with it. Here, j moves the page by a row, and the
-- cursor follows: it stays within the margin set by 'scrolloff', and waits on its line
-- while something tall goes past. At the ends of the note, where the page can't move,
-- the cursor does.
--
-- Longer moves speed up and slow down smoothly. A held key speeds up to CRUISE, and
-- slows to a stop when released. Each of its rows is drawn separately, because two rows
-- in one frame look like a stutter.
--
-- 'scrolloff' is 0 in the window meanwhile (reading.lua), or Neovim would move the page
-- too.

local M = {}

-- Presses closer together than this (ms) count as holding the key.
M.HOLD = 70
-- For a held key: top speed (rows per second, one per frame on most screens), and the
-- time to reach it and to stop (ms).
local CRUISE, RAMP, COAST = 60, 300, 160
-- The starting speed. Starting from 0 would cause a pause before the second row.
local SET_OFF = 20
-- How often to move the page (ms), and the most time one frame can count for. After a
-- slow frame, the page continues from where it is instead of jumping ahead.
local FRAME, LONGEST = 8, 24

-- State while attached:
--
--   win, buf, margin
--   line, col  where we last put the cursor
--   row        the window row the cursor stays on
--   moving     the direction j or k last moved the page (true is down)
--   view       the page when it last stood still
--   pressed    the last j or k: { at (time), down }
--   motion     the current motion, if any:
--     down, paging, clock, last (ms), done (rows so far)
--     held, x (rows), due (time of the next row)            for a held key
--     rows, time, from (starting speed, rows per ms)        for any other
--     target   optional, the view to end at
local state

local function height(win) return vim.fn.winheight(win) end

-- The first and last window row the cursor may be on.
local function bounds(win)
  local rows = height(win)
  local margin = math.max(0, math.min(state.margin, math.floor((rows - 1) / 2)))
  return margin + 1, rows - margin
end

-- Whether part of the note is below the window.
local function more_below(win)
  local last = vim.fn.line("$")
  if vim.fn.line("w$") < last then return true end
  local v = vim.fn.winsaveview()
  local info = vim.fn.getwininfo(win)[1]
  local rows = vim.api.nvim_win_text_height(win, { start_row = v.topline - 1 }).all
  local first = vim.api.nvim_win_text_height(win, { start_row = v.topline - 1, end_row = v.topline - 1 }).fill
  local skipped = v.skipcol > 0 and math.ceil(v.skipcol / math.max(1, info.width - info.textoff)) or 0
  return rows - (v.topline > 1 and first - v.topfill or 0) - skipped > height(win)
end

-- The number of screen rows a line takes: virtual ones above it (such as images), and
-- its own (0 if hidden). A fold counts as its first line.
local function rows_of(win, line)
  local size = vim.api.nvim_win_text_height(win, { start_row = line - 1, end_row = line - 1 })
  return size.fill, size.all - size.fill
end

-- The first line from `line`, going up or down, that takes up any rows.
local function with_rows(win, line, by)
  local count = vim.fn.line("$")
  while line >= 1 and line <= count do
    local first, last = vim.fn.foldclosed(line), vim.fn.foldclosedend(line)
    if first ~= -1 and first < line then
      line = by > 0 and last + 1 or first
    else
      local above, own = rows_of(win, line)
      if above + own > 0 then return line, above, own end
      line = by > 0 and math.max(line, last) + 1 or line - 1
    end
  end
end

-- Moves the page by one row. False if it can't move.
--
-- We don't use Ctrl-e and Ctrl-y, because at hidden lines they skip all the virtual
-- rows at once, or get stuck.
local function page(win, down)
  if down and not more_below(win) then return false end
  local v = vim.fn.winsaveview()
  local info = vim.fn.getwininfo(win)[1]
  local width = math.max(1, info.width - info.textoff)
  -- Where the page is now: `fill` rows of virtual lines are visible above its first
  -- line, or `past` rows of the line itself are already scrolled off.
  local line, above, own = with_rows(win, v.topline, 1)
  if not line then return false end
  local fill, past = v.topfill, math.floor(v.skipcol / width)
  if line ~= v.topline then fill, past = above, 0 end

  if down then
    if fill > (own > 0 and 0 or 1) then
      fill = fill - 1
    elseif past + 1 < own then
      fill, past = 0, past + 1
    else
      line, above = with_rows(win, math.max(line, vim.fn.foldclosedend(line)) + 1, 1)
      if not line then return false end
      fill, past = above, 0
    end
  elseif past > 0 then
    past = past - 1
  elseif fill < above and line > 1 then
    fill = fill + 1
  else
    line, above, own = with_rows(win, line - 1, -1)
    if not line then return false end
    fill, past = own > 0 and 0 or 1, math.max(0, own - 1)
  end
  v.topline, v.topfill, v.skipcol = line, fill, past * width
  if v.lnum < line then v.lnum, v.col, v.curswant = line, 0, 0 end
  vim.fn.winrestview(v)
  -- If the cursor is on a part of the line that's scrolled off, Neovim moves the page
  -- back. So put it further on in the line, or on the next one.
  local function refused() return past > 0 and v.lnum == line and vim.fn.winline() and vim.fn.winsaveview().skipcol ~= v.skipcol end
  if refused() then
    v.col = vim.fn.virtcol2col(win, line, math.floor((math.min(past + 1, own - 1) + 0.5) * width)) - 1
    v.curswant = nil
    vim.fn.winrestview(v)
  end
  if refused() then
    local below = with_rows(win, line + 1, 1)
    if not below then return false end
    v.lnum, v.col, v.curswant = below, 0, 0
    vim.fn.winrestview(v)
  end
  return true
end

-- The window row where the cursor's line ends. Counted, since winline() can be off by one
-- on Neovim 0.11.
local function line_end(win)
  local v = vim.fn.winsaveview()
  local info = vim.fn.getwininfo(win)[1]
  local rows = vim.api.nvim_win_text_height(win, { start_row = v.topline - 1, end_row = v.lnum - 1 }).all
  return rows - rows_of(win, v.topline) + v.topfill - math.floor(v.skipcol / math.max(1, info.width - info.textoff))
end

-- Moves the cursor one row of text, unless that passes `limit`. Returns whether it
-- moved.
local function cursor(down, limit)
  local before = vim.fn.winsaveview()
  local line
  -- Skip hidden lines, or Neovim would move the page to show the cursor.
  repeat
    line = vim.fn.line(".")
    vim.cmd("normal! " .. (down and "gj" or "gk"))
    local now = vim.fn.line(".")
    local fold = vim.fn.foldclosed(now)
  until now == line or select(2, rows_of(0, fold ~= -1 and fold or now)) > 0
  local row = vim.fn.winline()
  local after = vim.fn.winsaveview()
  local moved = before.lnum ~= after.lnum or before.col ~= after.col
  local scrolled = before.topline ~= after.topline or before.topfill ~= after.topfill or before.skipcol ~= after.skipcol
  if moved and not scrolled and (not limit or down and row <= limit or not down and row >= limit) then return true end
  if limit then vim.fn.winrestview(before) end
  return moved and not limit
end

M.page = page

-- One step of j or k, or of a key that only moves the page (`paging`). Returns what
-- moved: "cursor", "page" or nil.
local function step(win, down, paging)
  local first, last = bounds(win)
  local limit = down and last or first
  local row = vim.fn.winline()
  -- Once the page is moving, keep moving it, even if the cursor has room again.
  if not paging and state.moving ~= down then
    -- Repeat for hidden lines.
    while vim.fn.winline() == row and cursor(down, limit) do end
    if vim.fn.winline() ~= row then
      state.row = vim.fn.winline()
      return "cursor"
    end
  end
  -- If the cursor's line ends on the window's last row, it would stop the page from moving
  -- up. Move the cursor first.
  while not down and line_end(win) >= height(win) and cursor(false, 1) do end
  if page(win, down) then
    -- Put the cursor back on its row, or for j and k, at the margin.
    if not paging then state.row, state.moving = limit, down end
    local to = math.max(first, math.min(last, state.row))
    while cursor(down, to) do end
    return "page"
  end
  state.moving = nil
  local before = vim.api.nvim_win_get_cursor(win)
  while vim.fn.winline() == row and cursor(down) do end
  state.row = vim.fn.winline()
  return not vim.deep_equal(before, vim.api.nvim_win_get_cursor(win)) and "cursor" or nil
end

-- The cursor would jump between lines while the page moves, so hide it until it stops.
local shown
local function hide(yes)
  if yes and not shown then
    shown = vim.o.guicursor
    vim.api.nvim_set_hl(0, "NotedownNoCursor", { reverse = true, blend = 100 })
    vim.o.guicursor = "a:NotedownNoCursor"
  elseif not yes and shown then
    vim.o.guicursor, shown = shown, nil
  end
end

local function put()
  local at = vim.api.nvim_win_get_cursor(state.win)
  state.line, state.col = at[1], at[2]
  if not state.motion then state.view = vim.fn.winsaveview() end
  require("notedown.window").scrolled(state.win)
  require("notedown.render").stepped(state.buf)
end

local function here() return state and vim.api.nvim_get_current_win() == state.win and vim.api.nvim_get_current_buf() == state.buf end

local function stop()
  hide(false)
  if state then state.motion = nil end
end

-- Jumps to the end of the current motion.
local function finish()
  local m = state and state.motion
  if not m then return end
  stop()
  if not here() then return end
  if m.target then
    vim.fn.winrestview(m.target)
    state.row, state.moving = vim.fn.winline(), nil
  elseif m.rows then
    for _ = m.done + 1, m.rows do
      if not step(state.win, m.down, m.paging) then break end
    end
  end
  put()
end

-- Longer moves take more time, but not proportionally.
local function duration(rows) return math.min(480, 120 + 40 * math.sqrt(rows)) end

-- How many rows into a motion we are, and its speed. The curve starts at speed `from`
-- and ends at rest. From rest it's the usual smootherstep, 10t^3 - 15t^4 + 6t^5.
local function along(m)
  local t = math.min(1, m.clock / m.time)
  local v, d = m.from * m.time, m.rows
  local a, b, c = 10 * d - 6 * v, 8 * v - 15 * d, 6 * d - 3 * v
  return v * t + a * t ^ 3 + b * t ^ 4 + c * t ^ 5, (v + 3 * a * t ^ 2 + 4 * b * t ^ 3 + 5 * c * t ^ 4) / m.time
end

local function speed(m)
  if not m then return 0 end
  if m.rows then return math.max(0, (select(2, along(m)))) end
  local t = math.min(1, m.clock / RAMP)
  return m.from + (CRUISE / 1000 - m.from) * t * t * (3 - 2 * t)
end

-- The number of rows from view a down to view b.
local function between(win, a, b)
  if a.topline > b.topline then return -between(win, b, a) end
  local info = vim.fn.getwininfo(win)[1]
  local width = math.max(1, info.width - info.textoff)
  local function into(v) return (rows_of(win, v.topline)) - v.topfill + math.floor(v.skipcol / width) end
  local rows = into(b) - into(a)
  if b.topline > a.topline then
    rows = rows + vim.api.nvim_win_text_height(win, { start_row = a.topline - 1, end_row = b.topline - 2 }).all
  end
  return rows
end

M.between = between

-- Images get their size as they come near, which changes the distance to the target. So
-- measure again, and continue at the same speed.
local function aim(m)
  local at = vim.fn.winsaveview()
  -- Neovim may adjust the target too, if its cursor would now be off the page.
  vim.fn.winrestview(m.target)
  vim.fn.winline()
  m.target = vim.fn.winsaveview()
  vim.fn.winrestview(at)
  local left = between(state.win, at, m.target) * (m.down and 1 or -1)
  if math.abs(left - (m.rows - m.done)) < 3 then return end
  local from = speed(m)
  m.rows, m.done, m.clock, m.from = math.max(0, left), 0, 0, from
  m.time = duration(m.rows)
  if from > 0 then m.time = math.max(1, math.min(m.time, 2.5 * m.rows / from)) end
end

-- Works out when the next row of a held key is due.
local function next_row(m)
  local from = m.clock
  repeat
    m.clock = m.clock + 0.25
    if m.held then m.x = m.x + speed(m) * 0.25 end
  until m.held and m.x >= m.done + 1 or m.rows and (m.clock >= m.time or along(m) >= m.done + 1)
  m.due = m.due + m.clock - from
end

-- One frame for a held key: draws the next row if it's due. Returns the time until the
-- next frame (ms), or nil at the end.
local function row_frame(m)
  local now = vim.uv.hrtime() / 1e6
  if m.held and now - state.pressed.at > M.HOLD then
    -- The key was released.
    m.from = speed(m)
    m.held, m.clock, m.done, m.time = nil, 0, 0, COAST
    m.rows = math.max(1, math.floor(m.from * COAST / 2 + 0.5))
    m.due = m.drawn
    next_row(m)
  end
  if now >= m.due - 0.5 then
    local moved = step(state.win, m.down)
    m.done = m.done + 1
    hide(moved == "page")
    if not moved or m.rows and m.done >= m.rows then
      finish()
      return nil
    end
    put()
    vim.cmd("redraw")
    -- After a slow frame, delay the remaining rows instead of bunching them up.
    if now - m.due > 500 / CRUISE then m.due = now end
    m.drawn = m.due
    next_row(m)
  end
  -- Never wait longer than a frame, so that we notice when the key is released.
  return math.max(1, math.min(1000 / CRUISE, m.due - vim.uv.hrtime() / 1e6))
end

local function frame(m)
  if not state or state.motion ~= m then return false end
  if not here() or vim.fn.mode() ~= "n" then
    stop()
    return false
  end
  if m.due then return row_frame(m) end
  local now = vim.uv.hrtime() / 1e6
  local passed = math.min(LONGEST, now - m.last)
  m.last, m.clock = now, m.clock + passed
  if m.target then aim(m) end
  local to = m.clock >= m.time and m.rows or math.min(m.rows, math.floor(along(m) + 0.5))
  local moved = true
  while m.done < to and moved do
    moved = step(state.win, m.down, m.paging)
    m.done = m.done + 1
    hide(moved == "page")
  end
  if not moved or m.done >= m.rows then
    finish()
    return false
  end
  put()
  -- Draw now, or two steps could end up in one frame.
  if m.done > 0 then vim.cmd("redraw") end
  return true
end

local function start(m)
  m.clock, m.done, m.last = 0, 0, vim.uv.hrtime() / 1e6
  state.motion = m
  if m.held then
    m.drawn = m.drawn or m.last
    m.due = m.drawn
    next_row(m)
  end
  local timer = assert(vim.uv.new_timer())
  local waiting = false
  local function tick()
    if waiting then return end
    waiting = true
    vim.schedule(function()
      waiting = false
      if timer:is_closing() then return end
      local ok, more = pcall(frame, m)
      if ok and type(more) == "number" then
        vim.uv.update_time()
        return timer:start(math.floor(more + 0.5), 0, tick)
      end
      if ok and more then return end
      timer:close()
      if not ok then
        stop()
        error(more, 0)
      end
    end)
  end
  timer:start(0, m.held and 0 or FRAME, tick)
end

-- Moves the page smoothly by some rows, added to what's left of a motion the same way.
local function glide(down, rows, paging)
  local m = state.motion
  if m and m.target then
    finish()
    m = nil
  end
  local from = 0
  if m and m.down == down then
    from = speed(m)
    rows = rows + (m.rows and m.rows - m.done or 0)
  end
  local time = duration(rows)
  -- With more time than this, it would overshoot and come back.
  if from > 0 then time = math.min(time, 2.5 * rows / from) end
  start({ down = down, paging = paging, rows = rows, time = time, from = from })
end

-- j or k: moves one row, or keeps going while the key is held.
local function press(down, count)
  if count > 1 then return glide(down, count) end
  local now, before, m = vim.uv.hrtime() / 1e6, state.pressed, state.motion
  state.pressed = { at = now, down = down }
  -- Pressed again while slowing down: speed up again.
  local coasting = m and m.due and m.down == down
  if before and before.down == down and (now - before.at < M.HOLD or coasting) then
    if coasting and m.held then return end
    start({ down = down, held = true, from = math.max(SET_OFF / 1000, m and m.down == down and speed(m) or 0), x = 0,
      drawn = coasting and m.drawn or nil })
    return
  end
  finish()
  step(state.win, down)
  put()
end

-- The cursor jumped somewhere else. Scroll there smoothly from where the page was.
local function follow(win)
  local target, from = vim.fn.winsaveview(), state.view
  if not from or vim.fn.mode() ~= "n" or from.topline > vim.fn.line("$") then return end
  local rows = between(win, from, target)
  if math.abs(rows) < 2 then return end
  local down = rows > 0
  if math.abs(rows) > 2 * height(win) then
    -- For a long jump, only show the end of it.
    rows = height(win)
    state.row = vim.fn.winline()
    for _ = 1, rows do step(win, not down, true) end
  else
    -- Any cursor position on the page will do.
    vim.fn.winrestview(from)
    state.row = vim.fn.winline()
  end
  rows = math.abs(between(win, vim.fn.winsaveview(), target))
  if rows < 1 then return vim.fn.winrestview(target) end
  hide(true)
  start({ down = down, paging = true, rows = rows, time = duration(rows), from = 0, target = target })
end

local function key(lhs, plain, fn)
  vim.keymap.set("n", lhs, function()
    if not here() then
      return vim.api.nvim_feedkeys((vim.v.count > 0 and vim.v.count or "") .. vim.keycode(plain), "n", false)
    end
    fn(vim.v.count1)
  end, { buffer = state.buf, desc = "Reading mode: scroll" })
  state.keys[#state.keys + 1] = lhs
end

-- Starts smooth scrolling for the buffer in this window. `margin` is 'scrolloff'.
function M.attach(win, buf, margin)
  M.detach()
  state = { win = win, buf = buf, margin = margin, keys = {}, row = vim.api.nvim_win_call(win, vim.fn.winline),
    view = vim.api.nvim_win_call(win, vim.fn.winsaveview) }
  for _, lhs in ipairs({ "j", "gj", "<Down>" }) do key(lhs, "gj", function(n) press(true, n) end) end
  for _, lhs in ipairs({ "k", "gk", "<Up>" }) do key(lhs, "gk", function(n) press(false, n) end) end
  local wheel = tonumber(vim.o.mousescroll:match("ver:(%d+)")) or 3
  local function half() return math.max(1, math.floor(height(win) / 2)) end
  local function whole() return math.max(1, height(win) - 2) end
  local function one() return 1 end
  for down, keys in pairs({
    [true] = { ["<C-e>"] = one, ["<C-d>"] = half, ["<C-f>"] = whole, ["<PageDown>"] = whole },
    [false] = { ["<C-y>"] = one, ["<C-u>"] = half, ["<C-b>"] = whole, ["<PageUp>"] = whole },
  }) do
    for lhs, rows in pairs(keys) do key(lhs, lhs, function(n) glide(down, n * rows(), true) end) end
    local lhs = down and "<ScrollWheelDown>" or "<ScrollWheelUp>"
    key(lhs, lhs, function() if wheel > 0 then glide(down, wheel, true) end end)
  end
  -- Any other key finishes the motion first, so that it acts on the final position.
  local ours = {}
  for _, lhs in ipairs(state.keys) do ours[vim.keycode(lhs)] = true end
  vim.on_key(function(_, typed)
    if state and state.motion and typed and typed ~= "" and not ours[typed] then finish() end
  end, vim.api.nvim_create_namespace("notedown.scroll"))
  local group = vim.api.nvim_create_augroup("notedown.scroll", { clear = true })
  -- For zz and similar keys.
  vim.api.nvim_create_autocmd("WinScrolled", {
    group = group,
    pattern = tostring(win),
    callback = function() if here() and not state.motion then state.view = vim.fn.winsaveview() end end,
  })
  -- After any other cursor movement, keep the margin as Neovim would.
  vim.api.nvim_create_autocmd("CursorMoved", {
    group = group,
    buffer = buf,
    callback = function()
      if not here() then return end
      local at = vim.api.nvim_win_get_cursor(win)
      if at[1] == state.line and at[2] == state.col then return end
      stop()
      local first, last = bounds(win)
      local tries = height(win)
      while tries > 0 and vim.fn.winline() > last and page(win, true) do tries = tries - 1 end
      while tries > 0 and vim.fn.winline() < first and page(win, false) do tries = tries - 1 end
      state.row, state.moving = vim.fn.winline(), nil
      follow(win)
      put()
    end,
  })
end

function M.detach()
  if not state then return end
  stop()
  if vim.api.nvim_buf_is_valid(state.buf) then
    for _, lhs in ipairs(state.keys) do pcall(vim.keymap.del, "n", lhs, { buffer = state.buf }) end
  end
  vim.on_key(nil, vim.api.nvim_create_namespace("notedown.scroll"))
  vim.api.nvim_create_augroup("notedown.scroll", { clear = true })
  state = nil
end

return M
