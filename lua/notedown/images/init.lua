-- Images in notes, in a terminal with kitty's graphics protocol (Ghostty,
-- kitty):
--
--   >> latex     the formulas typeset, one per line, centered
--   >> mermaid   the diagram
--   >> tikz      the drawing
--   >> video     the video, played by <Space> on it
--   # and ##     larger headings
--   >> title     the title, larger than those, centered
--   ![alt](...)  the picture, centered, with its alt text as a caption
--   $x$          inline math, typeset in the line
--
-- Each hides the text under it, which shows while the cursor rests on it
-- (render.lua): a picture then shows below its line, the others not at all. A
-- heading being edited, or a formula or diagram in insert mode, isn't made into
-- an image until the cursor leaves it. A video stays while the cursor
-- is on it, below its text. What can't be made
-- shows as typed, with why below it (problems.lua). Where images can't be shown, the
-- text shows as typed. None show while rendering is off (:Notedown)
-- or in raw reading mode.
--
-- Its parts:
--
--   find      the images in a note
--   convert   making each one's PNG
--   problems  why one couldn't be made
--   cache     their files, and deleting old ones
--   store     the ones made, their sizes, and which the terminal has
--   layout    the marks that show one in place of its text
--   video     playing videos
--   terminal  kitty's graphics protocol
--
-- Those in the window, and a window's height above and below it, are drawn
-- (M.draw, by render.lua); once drawn they stay, so scrolling back finds them
-- in place.

local blocks = require("notedown.blocks")
local cache = require("notedown.images.cache")
local convert = require("notedown.images.convert")
local find = require("notedown.images.find")
local layout = require("notedown.images.layout")
local store = require("notedown.images.store")
local terminal = require("notedown.images.terminal")
local video = require("notedown.images.video")

local M = {}

local ns = vim.api.nvim_create_namespace("notedown.images")

-- Largest size of a picture or diagram: rows tall, and share of the window's
-- width; and rows of anything else, which can be as wide as the text. Each keeps
-- its shape.
local PICTURE_ROWS, PICTURE_WIDTH = convert.VIDEO_ROWS, 0.8
local MAX_ROWS = 40

-- How long after the window's last change of size to go by it, in ms, and after its text's.
local SETTLE, ZOOM_SETTLE = 300, 120

-- By buffer: { drawn, redraw }. drawn has the images drawn, by key (find.lua):
-- its marks' ids and rows, from the item's first, and what they were drawn for
-- (M.draw). redraw is what to call when one has been made.
local buffers = {}

-- Goes up when every image needs drawing again (the colorscheme changed).
local generation = 0

-- Room for the buffer's images, in the windows showing it: the text columns of
-- the narrowest (window.lua), the smallest width and height, and
-- the narrowest that wraps its lines.
local function room(buf)
  local size = { columns = require("notedown.window").columns(buf), width = vim.o.columns, height = vim.o.lines, wrap = math.huge }
  for _, w in ipairs(vim.fn.win_findbuf(buf)) do
    local i = vim.fn.getwininfo(w)[1]
    size.width = math.min(size.width, i.width)
    size.height = math.min(size.height, i.height)
    if vim.wo[w].wrap then size.wrap = math.min(size.wrap, i.width - i.textoff) end
  end
  return size
end

local function limits(item, size, bars)
  local width, height = size.width, math.min(size.height, MAX_ROWS)
  if item.type == "math" or item.type == "heading" then
    width = math.min(width, size.columns - bars)
  else
    width, height = math.min(width, math.floor(size.columns * PICTURE_WIDTH)), math.min(height, PICTURE_ROWS)
  end
  return math.max(1, math.min(width, layout.MAX)), math.max(1, height)
end

-- What says whether a row (from 0), or any from it to another, is one to draw:
-- those in the buffer's windows, and as many again either side.
function M.near(buf)
  local ranges = {}
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    local info = vim.fn.getwininfo(win)[1]
    ranges[#ranges + 1] = { info.topline - 1 - info.height, info.botline - 1 + info.height }
  end
  return function(first, last)
    for _, range in ipairs(ranges) do
      if (last or first) >= range[1] and first <= range[2] then return true end
    end
    return false
  end
end

-- The row (from 0) whose text shows: the cursor's, in the buffer you're in.
local function typed_row(buf)
  if buf ~= vim.api.nvim_get_current_buf() or require("notedown.render").renders_cursor(buf) then return -1 end
  return vim.fn.line(".") - 1
end

-- Whether an item the cursor is on may be about to change: each version of it
-- would be an image, made for nothing. (In normal mode a formula or diagram is
-- made while the cursor is still on it, so it's there when the cursor leaves.)
local function being_edited(item)
  return item.type == "heading" or item.type ~= "picture" and vim.fn.mode():find("^[iR]") ~= nil
end

-- Whether the item's marks are still where they were drawn, on the rows it has
-- now: a change elsewhere in the note moves them along with its text.
local function in_place(buf, item, drawn)
  for i, id in ipairs(drawn.ids) do
    if vim.api.nvim_buf_get_extmark_by_id(buf, ns, id, {})[1] ~= item.first + drawn.rows[i] then return false end
  end
  return true
end

-- Whether a video drawn in the buffer is on the screen.
local function on_screen(buf, drawn)
  if not vim.api.nvim_buf_is_valid(buf) then return false end
  local row = vim.api.nvim_buf_get_extmark_by_id(buf, ns, drawn.ids[1], {})[1]
  if not row or require("notedown.folds").closed_at(buf, row) then return false end
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    local info = vim.fn.getwininfo(win)[1]
    -- (it's below its last line, where that mark is, and can be seen above the next)
    if info.tabnr == vim.fn.tabpagenr() and row + 1 <= info.botline and row + 2 >= info.topline then
      return true
    end
  end
  return false
end

-- Tell video.lua which videos are drawn in the buffer.
local function sync_videos(buf, state, items)
  -- (one whose image is only away while text shows as typed goes on from there after)
  if not require("notedown.render").shows(buf) then
    for _, one in ipairs(state.videos or {}) do one.visible = function() return false end end
    return video.sync(buf, state.videos or {})
  end
  local list = {}
  for _, item in ipairs(items) do
    local drawn = state.drawn[item.key]
    if item.type == "video" and drawn and drawn.image.state == "ready" then
      list[#list + 1] = {
        image = drawn.image,
        source = item.source,
        visible = function() return on_screen(buf, drawn) end,
        changed = state.redraw,
        check_file = function()
          if convert.version(item.source.path) ~= drawn.version then state.redraw() end
        end,
      }
    end
  end
  state.videos = list
  video.sync(buf, list)
end

-- Whether the rows before and after the item are ones that always show, and have
-- no lines of their own added: blank, or before it a callout's first.
local function beside(scan, item)
  local function blank(row) return row >= 0 and scan.lines[row + 1] ~= nil and not scan.lines[row + 1]:find("%S") end
  local before = blank(item.first - 1)
  for _, block in ipairs(before and {} or scan.blocks) do
    before = before or block.first == item.first - 1 and block.kind.bg ~= nil and not block.kind.theorem
  end
  return before, blank(item.last + 1)
end

-- What gives a picture's caption, its *bold*, math and so on as they show (layout.lua's
-- caption). Its math's images are put in drawn.math.
local function caption(item, drawn, size, redraw)
  drawn.math = {}
  if not item.caption or item.type ~= "picture" then return nil end
  local pieces = require("notedown.pieces")
  local group = "NotedownImageCaption"
  local function picture(tex)
    local image = store.get({ kind = "inline", text = tex, color = group }, size.columns, redraw)
    if image.state ~= "ready" then return nil end
    local width, height = store.size(image, math.min(size.columns, layout.MAX), 1, true)
    table.insert(drawn.math, { image, width, height })
    return { layout.placeholders(width, height)[1], { store.show(image, width, height) }, width, image = true }
  end
  local shown = pieces.render(item.caption, 1, #item.caption, {}, pieces.math(item.caption), picture, group)
  return function(most)
    return vim.tbl_map(function(line) return { vim.tbl_map(pieces.chunk, line[1]), line[2] } end,
      require("notedown.paragraphs").lines(shown, most))
  end
end

-- Put the item's marks in the buffer, in place of the ones drawn before.
local function put(buf, item, drawn, lines, callouts, size, before_shows, after_shows, redraw)
  local bars = layout.bars(callouts)
  -- The widest line's width, how many lines from the first fit in the window, and
  -- the rows they all take.
  local widest, fitting, rows_typed = 0, 0, 0
  for i, line in ipairs(lines) do
    local width = vim.api.nvim_strwidth(line) + bars
    widest = math.max(widest, width)
    if width <= size.wrap and fitting == i - 1 then fitting = i end
    rows_typed = rows_typed + (size.wrap == math.huge and 1 or math.max(1, math.ceil(width / size.wrap)))
  end
  local before, after = layout.around(item, lines)
  local max_width, max_height = limits(item, size, bars)
  local width, height = store.size(drawn.image, max_width, max_height, #lines == 1 and (before or after))
  drawn.size = { width, height }
  local marks, hides = layout.marks(item, {
    lines = lines,
    width = width,
    height = height,
    group = store.show(drawn.image, width, height),
    columns = size.columns,
    wraps = widest > size.wrap,
    -- (a list's indent and a checkbox add up to 4 columns)
    fitting = fitting,
    typed = rows_typed,
    before = before_shows,
    after = after_shows,
    fits = widest + 4 < size.wrap and not lines[1]:sub(item.col + 1, item.end_col):find("[\128-\255\t]"),
    callouts = callouts,
    tinted = #callouts > 0 or item.source.color ~= nil,
    hidden = drawn.hidden,
    caption = caption(item, drawn, size, redraw),
  })
  local ids, rows = {}, {}
  for i, mark in ipairs(marks) do
    mark[3].id = drawn.ids[i]
    ids[i] = vim.api.nvim_buf_set_extmark(buf, ns, mark[1], mark[2], mark[3])
    rows[i] = mark[1] - item.first
  end
  for i = #marks + 1, #drawn.ids do vim.api.nvim_buf_del_extmark(buf, ns, drawn.ids[i]) end
  drawn.ids, drawn.rows, drawn.hides = ids, rows, hides
end

-- Put what's wrong with an item that couldn't be made in the buffer: below its
-- lines, which show as typed. Math in a line of text is in the color of an error,
-- with that only while the cursor is on it.
local function put_problem(buf, item, drawn, callouts, size)
  for _, id in ipairs(drawn.ids) do vim.api.nvim_buf_del_extmark(buf, ns, id) end
  drawn.ids, drawn.rows, drawn.hides = {}, {}, false
  local function add(row, col, opts)
    opts.strict = false
    drawn.ids[#drawn.ids + 1] = vim.api.nvim_buf_set_extmark(buf, ns, row, col, opts)
    drawn.rows[#drawn.rows + 1] = row - item.first
  end
  local inline = item.source.kind == "inline"
  if inline then
    add(item.first, item.col, { end_row = item.last, end_col = item.end_col, hl_group = "NotedownError", priority = 200 })
  end
  if item.type == "heading" or not drawn.image.problem or inline and not drawn.hidden then return end
  local bars = layout.bars(callouts)
  local lines = {}
  for i, text in ipairs(convert.wrap(drawn.image.problem, math.max(1, size.columns - bars - 3))) do
    local line = { { (i == 1 and "✗ " or "  ") .. text, "NotedownError" } }
    if bars > 0 then line = layout.in_callouts(callouts, vim.list_extend({ { (" "):rep(bars) } }, line)) end
    lines[i] = line
  end
  add(item.last, 0, { virt_lines = lines })
end

-- Whether the terminal has what's drawn, if it's an image; if it couldn't be made, whether
-- it isn't to be tried again.
local function there(drawn)
  for _, math in ipairs(drawn.math or {}) do
    if not store.sent(unpack(math)) then return false end
  end
  if drawn.image.state == "failed" then return not drawn.image.dropped end
  return drawn.size and store.sent(drawn.image, unpack(drawn.size))
end

-- Draw the buffer's images, shown in win: the ones not drawn yet, or drawn for
-- a different text, window, or place of the cursor.
function M.draw(buf, win)
  local state = buffers[buf]
  if not state or not terminal.supported(state.redraw) then return end

  local items = require("notedown.render").shows(buf) and find.items(buf) or {}
  local scan = blocks.scan(buf)
  local tick = vim.api.nvim_buf_get_changedtick(buf)
  local size = room(buf)
  local window = table.concat({ size.columns, size.width, size.height, size.wrap, generation }, " ")
  local typed = typed_row(buf)
  local is_near = M.near(buf)
  local folds = require("notedown.folds")
  local changed = false

  local function draw_item(item, drawn, hidden)
    -- A video's file, which may have been saved again, and whether it plays.
    local version
    if item.type == "video" then
      version = convert.version(item.source.path)
      local icon = drawn and video.playing(drawn.image) and "\u{f04c}" or "\u{f04b}"
      item.caption = icon .. " " .. vim.fs.basename(item.source.path)
      if drawn and (drawn.version ~= version or drawn.caption ~= item.caption) then drawn.text = nil end
    end
    if drawn and drawn.text and drawn.tick == tick and drawn.window == window and drawn.hidden == hidden
      and there(drawn) then
      return
    end
    if not drawn and hidden and being_edited(item) then return end
    local lines = vim.list_slice(scan.lines, item.first + 1, item.last + 1)
    local callouts = blocks.callouts(scan, item.first)
    if item.title then callouts[#callouts + 1] = item.title end
    -- All that its image and marks depend on, but for which rows it's on. (And
    -- a picture's file, looked at again when the cursor goes on or off it.)
    local before, after = beside(scan, item)
    local around = { window, item.col, item.end_col, tostring(before), tostring(after), table.concat(lines, "\n") }
    for _, callout in ipairs(callouts) do around[#around + 1] = callout.kind.bg end
    local text = table.concat(around, "\n")
    if drawn and drawn.text == text and drawn.hidden == hidden and there(drawn) and in_place(buf, item, drawn) then
      drawn.tick, drawn.window = tick, window
      return
    end
    local image = store.get(item.source, size.columns, state.redraw,
      { limits(item, size, layout.bars(callouts)) })
    if image.state == "making" or item.cell and image.state == "ready" then return end
    drawn = drawn or { ids = {} }
    drawn.tick, drawn.window, drawn.text, drawn.hidden, drawn.image = tick, window, text, hidden, image
    drawn.version, drawn.caption = version, item.caption
    state.drawn[item.key] = drawn
    if image.state == "failed" then
      put_problem(buf, item, drawn, callouts, size)
    else
      put(buf, item, drawn, lines, callouts, size, before, after, function()
        drawn.text = nil -- (math in its caption is made)
        state.redraw()
      end)
    end
    changed = true
  end

  local present = {}
  for _, item in ipairs(items) do
    -- (a folded block's first line shows as text instead)
    local closed = folds.closed_at(buf, item.first)
    present[item.key] = not (closed and closed.first == item.first and item.type == "heading") or nil
    if not closed and is_near(item.first, item.last) then draw_item(item, state.drawn[item.key], item.last >= typed and item.first <= typed) end
  end
  for key, drawn in pairs(state.drawn) do
    if not present[key] then
      for _, id in ipairs(drawn.ids) do vim.api.nvim_buf_del_extmark(buf, ns, id) end
      state.drawn[key] = nil
      changed = true
    end
  end
  sync_videos(buf, state, items)
  -- Nvim redraws only the lines whose marks changed, and gets the ones below
  -- wrong when several change height at once with hidden lines between them: have
  -- it redraw the window.
  if changed then vim.api.nvim__redraw({ buf = buf, valid = false }) end
end

-- The item on the row whose image is drawn, and what's drawn.
local function drawn_at(buf, row)
  local state = buffers[buf]
  if not state or next(state.drawn) == nil then return nil end
  for _, item in ipairs(find.items(buf)) do
    local drawn = state.drawn[item.key]
    if drawn and drawn.image.state == "ready" and row >= item.first and row <= item.last then return item, drawn end
  end
end

-- Whether an image shows on the row, in place of its text.
function M.shown_at(buf, row)
  local item, drawn = drawn_at(buf, row)
  return item ~= nil and item.type ~= "video" and not drawn.hidden
end

-- Whether an image shows on the row with its lines hidden.
function M.hidden_at(buf, row)
  local item, drawn = drawn_at(buf, row)
  return item ~= nil and drawn.hides and not drawn.hidden
end

-- The image of the video whose text the row is in.
function M.video_at(buf, row)
  local item, drawn = drawn_at(buf, row)
  return item and item.type == "video" and drawn.image or nil
end

local cleaned = false

-- Show images in the buffer; redraw is called when there are more to draw.
function M.attach(buf, redraw)
  if not cleaned then
    cleaned = true
    cache.clean_soon()
  end
  buffers[buf] = { drawn = {}, redraw = redraw }
end

function M.detach(buf)
  buffers[buf] = nil
  video.sync(buf, {})
end

-- <Space> plays and pauses the video the cursor is on, and is what it was
-- anywhere else. Called as the cursor moves.
function M.map_space(buf)
  local state = buffers[buf]
  if not state then return end
  local function under_cursor()
    if buf ~= vim.api.nvim_get_current_buf() then return nil end
    return M.video_at(buf, vim.api.nvim_win_get_cursor(0)[1] - 1)
  end
  local on_video = under_cursor() ~= nil
  if on_video and not state.space then
    local before = vim.fn.maparg("<Space>", "n", false, true)
    state.space = { before = before.buffer == 1 and before or nil }
    vim.keymap.set("n", "<Space>", function()
      local image = under_cursor()
      if image then video.toggle(image) end
    end, { buffer = buf, nowait = true, desc = "Play or pause the video" })
  elseif not on_video and state.space then
    pcall(vim.keymap.del, "n", "<Space>", { buffer = buf })
    if state.space.before then vim.fn.mapset("n", false, state.space.before) end
    state.space = nil
  end
end

local function redraw_all()
  for _, state in pairs(buffers) do state.redraw() end
end

-- The colors images are made in changed: draw them all again.
function M.recolor()
  store.recolor()
  generation = generation + 1
  redraw_all()
end

function M.setup()
  local group = vim.api.nvim_create_augroup("notedown.images", { clear = true })

  store.swapped = function()
    generation = generation + 1
    redraw_all()
  end

  -- Ghostty can lose images when its window is resized (another pane opening
  -- beside it, say): send them again once a resize settles. When it's its text that
  -- changed size, make them for that once it stops changing.
  local settle = assert(vim.uv.new_timer())
  local zoomed = false
  local function resend()
    store.resend()
    redraw_all()
  end
  vim.api.nvim_create_autocmd("VimResized", {
    group = group,
    callback = function()
      zoomed = store.resized() or zoomed
      store.hold(true)
      settle:start(zoomed and ZOOM_SETTLE or SETTLE, 0, vim.schedule_wrap(function()
        zoomed = false
        store.hold(false)
        generation = generation + 1
        resend()
      end))
    end,
  })
  vim.api.nvim_create_autocmd("VimSuspend", { group = group, callback = video.wait_all })
  vim.api.nvim_create_autocmd("VimResume", { group = group, callback = resend })
  -- What couldn't be downloaded is tried again on coming back to a note.
  vim.api.nvim_create_autocmd({ "BufEnter", "FocusGained" }, {
    group = group,
    callback = function(event)
      if (event.event == "FocusGained" or buffers[event.buf]) and store.retry() then redraw_all() end
    end,
  })
  -- (a video's file may have been saved again meanwhile)
  vim.api.nvim_create_autocmd({ "FocusGained", "TabEnter" }, { group = group, callback = redraw_all })
  -- (scheduled, for highlights.lua to set the colors images are made in first)
  vim.api.nvim_create_autocmd("ColorScheme", {
    group = group,
    callback = vim.schedule_wrap(M.recolor),
  })
  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = group,
    callback = function()
      video.stop_all()
      store.clear()
    end,
  })
end

return M
