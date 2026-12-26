-- Shows images in notes, in terminals with kitty's graphics protocol (Ghostty and
-- kitty):
--
--   >> latex     formulas, one per line, centered
--   >> mermaid   a diagram
--   >> tikz      a drawing
--   >> video     a video; Space plays and pauses it
--   >> title     the note's title, large and centered
--   # and ##     larger headings
--   >> image     a picture, centered, with its caption
--   $x$          math in a line of text
--
-- An image replaces its text. With the cursor on it, the text shows instead
-- (render.lua); a picture then moves below its line, and a video always stays there.
-- Headings aren't made while the cursor is on them, and formulas and diagrams aren't
-- while in insert mode. If an image can't be made, its text shows with the reason below
-- (problems.lua). No images are shown when rendering is off (:Notedown) or in raw mode.
--
-- The parts:
--
--   find      finds the images in a note
--   convert   makes the PNGs
--   latex     typesets formulas and drawings, for convert
--   titles    draws headings and titles, for convert
--   programs  runs the programs that convert needs
--   font      finds the terminal's font
--   png       reads the size and density of PNGs
--   problems  explains why one couldn't be made
--   cache     deletes old files
--   store     keeps track of images, their sizes, and which the terminal has
--   layout    makes the marks that show an image in place of its text
--   video     plays videos
--   terminal  speaks kitty's graphics protocol
--
-- Images are drawn (M.draw) when they're in the window or within a window's height of
-- it. They then stay, so that scrolling back is instant.

local blocks = require("notedown.blocks")
local cache = require("notedown.images.cache")
local convert = require("notedown.images.convert")
local find = require("notedown.images.find")
local layout = require("notedown.images.layout")
local store = require("notedown.images.store")
local terminal = require("notedown.images.terminal")
local util = require("notedown.util")
local video = require("notedown.images.video")

local M = {}

local ns = vim.api.nvim_create_namespace("notedown.images")

-- The most rows of a picture or diagram without a size. The setting image_width has its
-- width. Other images can be as wide as the text, and MAX_ROWS tall.
local PICTURE_ROWS = convert.VIDEO_ROWS
local MAX_ROWS = 40

-- How long to wait after the last change of the window's size, or of the text's size
-- (ms).
local SETTLE, ZOOM_SETTLE = 300, 120

-- By buffer: { drawn, redraw, videos, space }. `drawn` has the drawn images by key
-- (find.lua): the ids and rows of their marks, and what they were drawn for. `redraw`
-- is called when an image has been made.
local buffers = {}

-- Goes up when all images have to be drawn again, as after a colorscheme change.
local generation = 0

-- The space for images, if the buffer is in several windows: the narrowest text width
-- (window.lua), the smallest width and height, and the narrowest width that wraps
-- lines.
local function room(buf)
  local size = { columns = require("notedown.window").columns(buf), width = vim.o.columns, height = vim.o.lines, wrap = math.huge }
  for _, w in ipairs(vim.fn.win_findbuf(buf)) do
    local i = vim.fn.getwininfo(w)[1]
    size.width = math.min(size.width, i.width)
    size.height = math.min(size.height, i.height)
    if vim.wo[w].wrap then size.wrap = math.min(size.wrap, require("notedown.window").text_width(w)) end
  end
  return size
end

local function limits(item, size, bars)
  local width, height = size.width, math.min(size.height, MAX_ROWS)
  if item.type == "math" or item.type == "heading" then
    width = math.min(width, size.columns - bars)
  elseif item.share then
    -- Leave rows for the caption and the breadcrumb, since a taller one can't be scrolled.
    width, height = math.floor((size.columns - bars) * item.share + 0.5), size.height - 3
  else
    width, height = math.min(width, math.floor(size.columns * require("notedown.config").get("image_width") / 100)), math.min(height, PICTURE_ROWS)
  end
  local across, down = layout.frame(item)
  if across > 0 then
    -- With a size, the box is that wide.
    width = math.min(item.share and width - across or width, size.columns - bars - across)
    height = height - down
  end
  return math.max(1, math.min(width, layout.MAX)), math.max(1, math.min(height, layout.MAX))
end

-- Returns a function that tells whether a row, or any row in a range (from 0), is in
-- one of the buffer's windows or within a window's height of it.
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

-- The row (from 0) that shows as typed: the cursor's, if this is the current buffer.
-- Else -1.
local function typed_row(buf)
  if buf ~= vim.api.nvim_get_current_buf() or require("notedown.render").renders_cursor(buf) then return -1 end
  return vim.fn.line(".") - 1
end

-- Whether the user may be editing the item under the cursor. We then wait, since every
-- version of it would become an image. In normal mode, formulas and diagrams are made
-- right away, so they're ready when the cursor leaves.
local function being_edited(item)
  return item.type == "heading" or util.is_typing()
end

-- Whether the item's marks are still in the right rows. Changes elsewhere in the note
-- move them along with the text.
local function in_place(buf, item, drawn)
  for i, id in ipairs(drawn.ids) do
    if vim.api.nvim_buf_get_extmark_by_id(buf, ns, id, {})[1] ~= item.first + drawn.rows[i] then return false end
  end
  return true
end

-- Whether a drawn video is on the screen.
local function on_screen(buf, drawn)
  if not vim.api.nvim_buf_is_valid(buf) then return false end
  local row = vim.api.nvim_buf_get_extmark_by_id(buf, ns, drawn.ids[1], {})[1]
  if not row or require("notedown.folds").closed_at(buf, row) then return false end
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    local info = vim.fn.getwininfo(win)[1]
    -- The video is below its last line, so it can be visible even when that line isn't.
    if info.tabnr == vim.fn.tabpagenr() and row + 1 <= info.botline and row + 2 >= info.topline then
      return true
    end
  end
  return false
end

-- Tells video.lua which videos are drawn in the buffer.
local function sync_videos(buf, state, items)
  -- While the note shows as typed, pause the videos, so they can continue afterwards.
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

-- The callouts that the item is in, outermost first. A theorem's title is in the theorem.
local function callouts_around(scan, item)
  local callouts = blocks.callouts(scan, item.first)
  if item.title then callouts[#callouts + 1] = item.title end
  return callouts
end

-- Whether the rows before and after the item are always visible and have no lines added
-- by others. That's the case for blank ones, and before it, for a callout's first line.
local function beside(scan, item)
  local function blank(row) return row >= 0 and scan.lines[row + 1] ~= nil and not scan.lines[row + 1]:find("%S") end
  local block = scan.block[item.first - 1]
  local before = blank(item.first - 1) or (block ~= nil and block.first == item.first - 1 and block.kind.bg ~= nil and not block.kind.theorem)
  return before, blank(item.last + 1)
end

-- Returns a function that gives the caption of a picture or video with its styles and math
-- (see `caption` in layout.lua). A video's starts with an icon that tells whether it's
-- playing, and is the file's name if the note has none. The images of its math are kept in
-- drawn.math.
local function caption(item, drawn, size, redraw)
  drawn.math = {}
  if not item.caption and not item.icon then return nil end
  local pieces = require("notedown.pieces")
  local group = "NotedownImageCaption"
  local function picture(tex)
    local image = store.get({ kind = "inline", text = tex, color = group }, size.columns, redraw)
    if image.state ~= "ready" then return nil end
    local width, height = store.size(image, math.min(size.columns, layout.MAX), 1, true)
    table.insert(drawn.math, { image, width, height })
    return { layout.placeholders(width, height)[1], { store.show(image, width, height) }, width, image = true }
  end
  local shown = item.caption and pieces.render(item.caption, 1, #item.caption, {}, pieces.math(item.caption), picture, group)
  if item.icon then
    local function plain(text) return { text, { group }, vim.api.nvim_strwidth(text) } end
    shown = vim.list_extend({ plain(item.icon .. " ") }, shown or { plain(vim.fs.basename(item.source.path)) })
  end
  return function(most)
    return vim.tbl_map(function(line) return { vim.tbl_map(pieces.chunk, line[1]), line[2] } end,
      require("notedown.paragraphs").lines(shown, most))
  end
end

-- Puts the item's marks in the buffer, replacing the old ones. `place` has:
--
--   lines          the item's lines
--   callouts       from callouts_around
--   size           from room
--   before, after  from beside
--   redraw         draws the item again
local function put(buf, item, drawn, place)
  local lines, callouts, size = place.lines, place.callouts, place.size
  local bars = layout.bars(callouts)
  -- The width of the widest line, how many lines from the first fit in the window, and
  -- how many rows all lines take.
  local widest, fitting, rows_typed = 0, 0, 0
  for i, line in ipairs(lines) do
    -- Before Neovim 0.13, the hidden spaces before a line count when it wraps.
    local spaces = vim.fn.has("nvim-0.13") == 0 and blocks.scan(buf).concealed[item.first + i - 1] or 0
    local width = vim.api.nvim_strwidth(line) + bars + spaces
    widest = math.max(widest, width)
    if width <= size.wrap and fitting == i - 1 then fitting = i end
    rows_typed = rows_typed + (size.wrap == math.huge and 1 or math.max(1, math.ceil(width / size.wrap)))
  end
  local before, after = layout.around(item, lines)
  local max_width, max_height = limits(item, size, bars)
  local width, height = store.size(drawn.image, max_width, max_height, #lines == 1 and (before or after), item.share ~= nil)
  drawn.size = { width, height }
  local marks, hides = layout.marks(item, {
    lines = lines,
    width = width,
    height = height,
    group = store.show(drawn.image, width, height),
    columns = size.columns,
    wraps = widest > size.wrap,
    -- Add 4 columns for a list's indent and a checkbox.
    fitting = fitting,
    typed = rows_typed,
    before = place.before,
    after = place.after,
    fits = widest + 4 < size.wrap and not lines[1]:sub(item.col + 1, item.end_col):find("[\128-\255\t]"),
    callouts = callouts,
    tinted = #callouts > 0 or item.source.color ~= nil,
    hidden = drawn.hidden,
    caption = caption(item, drawn, size, place.redraw),
  })
  local ids, rows, scan = {}, {}, blocks.scan(buf)
  for i, mark in ipairs(marks) do
    mark[3].id = drawn.ids[i]
    ids[i] = vim.api.nvim_buf_set_extmark(buf, ns, mark[1], blocks.place(scan, unpack(mark)))
    rows[i] = mark[1] - item.first
  end
  for i = #marks + 1, #drawn.ids do vim.api.nvim_buf_del_extmark(buf, ns, drawn.ids[i]) end
  drawn.ids, drawn.rows, drawn.hides = ids, rows, hides
end

-- Shows why an item couldn't be made, below its text. Math in a line of text is colored
-- as an error instead, and only shows the reason while the cursor is on it.
local function put_problem(buf, item, drawn, callouts, size)
  for _, id in ipairs(drawn.ids) do vim.api.nvim_buf_del_extmark(buf, ns, id) end
  drawn.ids, drawn.rows, drawn.hides = {}, {}, false
  local function add(row, col, opts)
    opts.strict = false
    drawn.ids[#drawn.ids + 1] = vim.api.nvim_buf_set_extmark(buf, ns, row, blocks.place(blocks.scan(buf), row, col, opts))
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

-- Whether the terminal still has the drawn images. For one that failed, whether it
-- should stay that way instead of being tried again.
local function there(drawn)
  for _, math in ipairs(drawn.math or {}) do
    if not store.sent(unpack(math)) then return false end
  end
  if drawn.image.state == "failed" then return not drawn.image.dropped end
  return drawn.size and store.sent(drawn.image, unpack(drawn.size))
end

-- Draws the images of the buffer. Skips those already drawn for the same text, window and
-- cursor position.
function M.draw(buf)
  local state = buffers[buf]
  if not state or not terminal.supported(state.redraw) then return end

  local items = require("notedown.render").shows(buf) and find.items(buf) or {}
  local scan = blocks.scan(buf)
  local tick = vim.api.nvim_buf_get_changedtick(buf)
  local size = room(buf)
  local window = table.concat({ size.columns, size.width, size.height, size.wrap, generation, find.place(buf) }, " ")
  local typed = typed_row(buf)
  local is_near = M.near(buf)
  local folds = require("notedown.folds")
  local changed = false

  local function draw_item(item, drawn, hidden)
    -- For videos, check if the file has changed and whether it's playing.
    local version
    if item.type == "video" then
      version = convert.version(item.source.path)
      item.icon = drawn and video.playing(drawn.image) and "\u{f04c}" or "\u{f04b}"
      if drawn and (drawn.version ~= version or drawn.icon ~= item.icon) then drawn.text = nil end
    end
    if drawn and drawn.text and drawn.tick == tick and drawn.window == window and drawn.hidden == hidden
      and there(drawn) then
      return
    end
    if not drawn and hidden and being_edited(item) then return end
    local lines = vim.list_slice(scan.lines, item.first + 1, item.last + 1)
    local callouts = callouts_around(scan, item)
    -- Everything the image and its marks depend on, except its row. (A picture's file
    -- is checked again when the cursor enters or leaves it.)
    local before, after = beside(scan, item)
    local around = { window, scan.pad[item.first], item.col, item.end_col, tostring(before), tostring(after), item.number or "", table.concat(lines, "\n") }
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
    drawn.version, drawn.icon = version, item.icon
    state.drawn[item.key] = drawn
    if image.state == "failed" then
      put_problem(buf, item, drawn, callouts, size)
    else
      local function redraw()
        drawn.text = nil -- its caption's math is ready
        state.redraw()
      end
      put(buf, item, drawn, { lines = lines, callouts = callouts, size = size, before = before, after = after, redraw = redraw })
    end
    changed = true
  end

  local present = {}
  for _, item in ipairs(items) do
    -- The first line of a folded block shows as text.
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
  -- Neovim only redraws lines whose marks changed, and gets the ones below wrong if
  -- several change height at once with hidden lines in between. So redraw the whole
  -- window.
  if changed then vim.api.nvim__redraw({ buf = buf, valid = false }) end
end

-- For live.lua: whether the images of what's at a position in `buf` are made, and without
-- an error, to be shown in `shown`. If they still have to be made, calls `again` when
-- they are.
function M.ready(buf, shown, row, col, again)
  if not terminal.supported() then return true end
  local size, scan, ready = room(shown), blocks.scan(buf), true
  col = col - (scan.pad[row] or 0)
  for _, item in ipairs(find.items(buf)) do
    local inside = row >= item.first and row <= item.last
      and (item.source.kind ~= "inline" or item.first ~= item.last or col >= item.col and col <= item.end_col)
    if inside and item.type ~= "video" and item.type ~= "picture" then
      local callouts = callouts_around(scan, item)
      local image = store.get(item.source, size.columns, again, { limits(item, size, layout.bars(callouts)) })
      ready = ready and image.state == "ready"
    end
  end
  return ready
end

-- The item whose image is drawn on the row, and its state.
local function drawn_at(buf, row)
  local state = buffers[buf]
  if not state or next(state.drawn) == nil then return nil end
  for _, item in ipairs(find.items(buf)) do
    local drawn = state.drawn[item.key]
    if drawn and drawn.image.state == "ready" and row >= item.first and row <= item.last then return item, drawn end
  end
end

-- Whether an image replaces the text on the row.
function M.shown_at(buf, row)
  local item, drawn = drawn_at(buf, row)
  return item ~= nil and item.type ~= "video" and not drawn.hidden
end

-- Whether the row is hidden by an image.
function M.hidden_at(buf, row)
  local item, drawn = drawn_at(buf, row)
  return item ~= nil and drawn.hides and not drawn.hidden
end

-- The image of the video whose text is on the row.
function M.video_at(buf, row)
  local item, drawn = drawn_at(buf, row)
  return item and item.type == "video" and drawn.image or nil
end

local cleaned = false

-- Starts showing images in the buffer. `redraw` is called when more are ready.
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

-- Maps Space to play and pause while the cursor is on a video, and restores it
-- elsewhere. Called when the cursor moves.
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

-- Draws all images again, after a change of colors.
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

  -- Ghostty can lose images when its window is resized, so send them again once the
  -- size stops changing. If the text size changed, make them again too.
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
  -- Try failed downloads again when returning to a note.
  vim.api.nvim_create_autocmd({ "BufEnter", "FocusGained" }, {
    group = group,
    callback = function(event)
      if (event.event == "FocusGained" or buffers[event.buf]) and store.retry() then redraw_all() end
    end,
  })
  -- A video's file may have changed meanwhile.
  vim.api.nvim_create_autocmd({ "FocusGained", "TabEnter" }, { group = group, callback = redraw_all })
  -- Scheduled, so that highlights.lua sets the new colors first.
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
