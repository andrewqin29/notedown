-- Scrolling in reading mode (reading.lua): the page glides, a row of the screen at a time.
--
-- A drawing or a formula is many rows but one place for the cursor, so on its own j goes
-- over all of it at once, and with 'scrolloff' the page jumps as far. Here a key moves
-- the page, a row for each j, and the cursor comes along: it keeps to the margin
-- 'scrolloff' sets, waits on its line while something large goes by, and then goes past it.
-- Where the page can't move, at the note's start and end, the cursor moves.
--
-- Anything further than a row speeds up and slows down along a sigmoid. A key that's held
-- speeds up to CRUISE, and coasts to a stop when it's let go.
--
-- Nvim would move the page to keep 'scrolloff' itself, so it's 0 in the window meanwhile
-- (reading.lua), and the margin is kept here.

local M = {}

-- A key that comes again within HOLD ms is held.
M.HOLD = 70
-- Rows a second while it's held (one for each frame of most screens), and the ms to get
-- there and to stop.
local CRUISE, RAMP, COAST = 60, 300, 160
-- How often the page is moved, in ms, and the most a frame counts for: after a slow one the
-- page goes on from where it is, and doesn't leap to where it would have been.
local FRAME, LONGEST = 8, 24

-- While attached: { win, buf, margin, line, col (where the cursor was put), row (of the window
-- it keeps to), moving (the way j or k last moved the page: down?), view (the page when it was
-- last at rest), pressed (when j or k last was, and which), motion }.
--
-- motion: { down, paging, clock, last (ms), done (rows) }, and either held = true, from and x
-- (rows), or rows, time, from (the speed it starts at, in rows a ms) and maybe target (the
-- view to end at).
local state

local function height(win) return vim.fn.winheight(win) end

-- The first and last row the cursor keeps to.
local function bounds(win)
  local rows = height(win)
  local margin = math.max(0, math.min(state.margin, math.floor((rows - 1) / 2)))
  return margin + 1, rows - margin
end

-- Whether there's more of the note below the window.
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

-- A line's rows: those added above it (images, and what's drawn for hidden lines), and its
-- own, none if it's hidden. A fold is its first line.
local function rows_of(win, line)
  local size = vim.api.nvim_win_text_height(win, { start_row = line - 1, end_row = line - 1 })
  return size.fill, size.all - size.fill
end

-- The first line from that one on, by that step, with any rows.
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

-- Move the page a row, down or up. Whether it could.
--
-- (Not with Ctrl-e and Ctrl-y: past lines that are hidden, they go over all the rows in
-- their place at once, or stay where they are.)
local function page(win, down)
  if down and not more_below(win) then return false end
  local v = vim.fn.winsaveview()
  local info = vim.fn.getwininfo(win)[1]
  local width = math.max(1, info.width - info.textoff)
  -- Where the page is: the rows above its first line that show, or that many of its own are past it.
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
  return true
end

-- Move the cursor a row of text, if that keeps it before the limit. Whether it did.
local function cursor(down, limit)
  local before = vim.fn.winsaveview()
  vim.cmd("normal! " .. (down and "gj" or "gk"))
  local row = vim.fn.winline()
  local after = vim.fn.winsaveview()
  local moved = before.lnum ~= after.lnum or before.col ~= after.col
  local scrolled = before.topline ~= after.topline or before.topfill ~= after.topfill or before.skipcol ~= after.skipcol
  if moved and not scrolled and (not limit or down and row <= limit or not down and row >= limit) then return true end
  if limit then vim.fn.winrestview(before) end
  return moved and not limit
end

-- One step of j or k, or with paging of a key that only moves the page. What moved, if anything.
local function step(win, down, paging)
  local first, last = bounds(win)
  local limit = down and last or first
  local row = vim.fn.winline()
  -- (once the page moves it goes on, though the cursor may have room again)
  if not paging and state.moving ~= down then
    -- (more than once for lines that are hidden)
    while vim.fn.winline() == row and cursor(down, limit) do end
    if vim.fn.winline() ~= row then
      state.row = vim.fn.winline()
      return "cursor"
    end
  end
  -- (at the window's last row it would keep the page from going up: past what's above it)
  if not down and row >= height(win) then cursor(false, 1) end
  if page(win, down) then
    -- The cursor goes back to the row it was on, or for j and k to the margin.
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

-- The cursor hops from line to line while the page glides, so it's hidden until it stops.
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
  require("notedown.render").stepped(state.buf)
end

local function here() return state and vim.api.nvim_get_current_win() == state.win and vim.api.nvim_get_current_buf() == state.buf end

local function stop()
  hide(false)
  if state then state.motion = nil end
end

-- Be where the motion was going, at once.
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

-- Longer for more rows, but not by as much.
local function duration(rows) return math.min(480, 120 + 40 * math.sqrt(rows)) end

-- How far along a motion of so many rows is, and its speed: from a speed to rest, both evenly
-- (from rest it's the sigmoid 10t^3 - 15t^4 + 6t^5).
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

-- How many rows down the page one view is from another.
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

-- Images are laid out as they come near, so the way to the target may have grown or shrunk
-- since: aim again, going on at the same speed.
local function aim(m)
  local at = vim.fn.winsaveview()
  -- (the target too: the cursor's line may be out of the window there now)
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

local function frame(m)
  if not state or state.motion ~= m then return false end
  if not here() or vim.fn.mode() ~= "n" then
    stop()
    return false
  end
  local now = vim.uv.hrtime() / 1e6
  local passed = math.min(LONGEST, now - m.last)
  m.last, m.clock = now, m.clock + passed
  if m.target then aim(m) end
  local to
  if m.held then
    if now - state.pressed.at > M.HOLD then
      -- let go
      m.from = speed(m)
      m.held, m.clock, m.done, m.time = nil, 0, 0, COAST
      m.rows = math.max(1, math.floor(m.from * COAST / 2 + 0.5))
      return true
    end
    m.x = m.x + speed(m) * passed
    to = math.floor(m.x)
  else
    to = m.clock >= m.time and m.rows or math.min(m.rows, math.floor(along(m) + 0.5))
  end
  local moved = true
  while m.done < to and moved do
    moved = step(state.win, m.down, m.paging)
    m.done = m.done + 1
    hide(moved == "page")
  end
  if not moved or m.rows and m.done >= m.rows then
    finish()
    return false
  end
  put()
  -- (else two steps may be drawn as one)
  if m.done > 0 then vim.cmd("redraw") end
  return true
end

local function start(m)
  m.clock, m.done, m.last = 0, 0, vim.uv.hrtime() / 1e6
  state.motion = m
  local timer = assert(vim.uv.new_timer())
  local waiting = false
  timer:start(0, FRAME, function()
    if waiting then return end
    waiting = true
    vim.schedule(function()
      waiting = false
      if timer:is_closing() then return end
      local ok, more = pcall(frame, m)
      if ok and more then return end
      timer:close()
      if not ok then
        stop()
        error(more, 0)
      end
    end)
  end)
end

-- Glide so many rows, after those still to go that way.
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
  -- (or it would go past it and back)
  if from > 0 then time = math.min(time, 2.5 * rows / from) end
  start({ down = down, paging = paging, rows = rows, time = time, from = from })
end

-- j or k: a row, or while it's held on and on.
local function press(down, count)
  if count > 1 then return glide(down, count) end
  local now, before, m = vim.uv.hrtime() / 1e6, state.pressed, state.motion
  state.pressed = { at = now, down = down }
  if before and before.down == down and now - before.at < M.HOLD then
    if m and m.held and m.down == down then return end
    start({ down = down, held = true, from = m and m.down == down and speed(m) or 0, x = 0 })
    return
  end
  finish()
  step(state.win, down)
  put()
end

-- The cursor went somewhere else, and the page with it: glide there from where it was.
local function follow(win)
  local target, from = vim.fn.winsaveview(), state.view
  if not from or vim.fn.mode() ~= "n" or from.topline > vim.fn.line("$") then return end
  local rows = between(win, from, target)
  if math.abs(rows) < 2 then return end
  local down = rows > 0
  if math.abs(rows) > 2 * height(win) then
    -- (only the end of a long way)
    rows = height(win)
    state.row = vim.fn.winline()
    for _ = 1, rows do step(win, not down, true) end
  else
    -- (with the cursor on the page: anywhere on it)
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

-- Scroll like this in the window, reading the buffer, until detached. margin is 'scrolloff'.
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
  -- Any other key is for where the page is going.
  local ours = {}
  for _, lhs in ipairs(state.keys) do ours[vim.keycode(lhs)] = true end
  vim.on_key(function(_, typed)
    if state and state.motion and typed and typed ~= "" and not ours[typed] then finish() end
  end, vim.api.nvim_create_namespace("notedown.scroll"))
  local group = vim.api.nvim_create_augroup("notedown.scroll", { clear = true })
  -- (zz and the like)
  vim.api.nvim_create_autocmd("WinScrolled", {
    group = group,
    pattern = tostring(win),
    callback = function() if here() and not state.motion then state.view = vim.fn.winsaveview() end end,
  })
  -- After any other move the margin is kept as nvim does.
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
