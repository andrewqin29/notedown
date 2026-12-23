-- :live splits a note's window in two: the note as typed, to edit, and a live preview
-- that can only be read. :live again, or closing either window, goes back.
--
-- What we draw belongs to the buffer, not the window, so the preview needs a buffer of
-- its own: a copy of the note, which we update after each change.
--
-- The windows are beside each other if the note's window was clearly wider than tall, and
-- otherwise one above the other. :live flip swaps them.
--
-- Both show the same place: the line with the cursor is at the same height in each. The
-- current window leads, and the other follows.

local M = {}

-- How long to wait after a key before updating the preview, and the longest it can be
-- behind while typing (ms).
local PAUSE, BEHIND = 60, 250
-- The time between two steps of the preview while it scrolls (ms), and how much of the
-- remaining way each one goes.
local FRAME, PART = 8, 0.15
-- How many times wider than tall (in pixels) the space has to be for windows beside each
-- other, since lines get half the width. SLACK is how far past that it has to be before an
-- open preview moves, so that it doesn't go back and forth.
local WIDE, SLACK = 1.2, 1.1

-- What's open, or nil:
--
--   note, copy      the buffers
--   editor, preview the windows
--   beside          whether they're beside each other
--   timer           waits to update the preview
--   since           the time of the first change that isn't in the preview yet
--   at              where the preview is: { line, row, page }, the line that is on window
--                   row `row`, and which part of the note was in the editor then
--   glide           the timer of the preview's scrolling, and `target`, the view it ends at
local state

-- Whether the preview is before the note: on the left, or above. Kept until Neovim closes.
local flipped = false

local function valid(win, buf) return vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == buf end

local function inserting() return vim.fn.mode():find("^[iR]") ~= nil end

-- Position ----------------------------------------------------------------

-- The rows a line takes in the current window: virtual ones above it, and its own.
local function rows_of(line)
  local size = vim.api.nvim_win_text_height(0, { start_row = line - 1, end_row = line - 1 })
  return size.fill, size.all - size.fill
end

-- The first line from `line` that takes any rows of its own. On a hidden one, Neovim would
-- move the page to show the cursor.
local function shown_from(line)
  while line < vim.fn.line("$") and select(2, rows_of(line)) == 0 do line = line + 1 end
  return line
end

-- The view of the current window that has `line` on window row `row` (from 0), or as
-- close as possible without showing anything past the end.
local function view_of(line, row, height, width)
  local last = vim.fn.line("$")
  local function view(from, rows)
    local top = vim.fn.foldclosed(from) ~= -1 and vim.fn.foldclosed(from) or from
    local fill = rows_of(top)
    if rows <= fill then return { topline = top, topfill = math.max(0, rows), skipcol = 0 } end
    rows = rows - fill
    while top > 1 do
      local before = vim.fn.foldclosed(top - 1) ~= -1 and vim.fn.foldclosed(top - 1) or top - 1
      local above, own = rows_of(before)
      if rows == 0 then break end
      if rows <= own then return { topline = before, topfill = 0, skipcol = (own - rows) * width } end
      if rows <= own + above then return { topline = before, topfill = rows - own, skipcol = 0 } end
      top, fill, rows = before, above, rows - own - above
    end
    return { topline = top, topfill = fill, skipcol = 0 }
  end
  local own = select(2, rows_of(last))
  local found, lowest = view(line, row), view(last, height - own)
  local past = found.topline > lowest.topline
    or found.topline == lowest.topline and (found.topfill < lowest.topfill or found.skipcol > lowest.skipcol)
  return past and lowest or found
end

local function stop_gliding()
  if state and state.glide then
    state.glide:close()
    state.glide, state.target = nil, nil
  end
end

-- Scrolls the preview to a view in small steps.
local function glide(target)
  local s = state
  s.target = target
  if s.glide then return end
  local scroll = require("notedown.scroll")
  s.glide = assert(vim.uv.new_timer())
  s.glide:start(0, FRAME, vim.schedule_wrap(function()
    if state ~= s or not s.glide then return end
    if not valid(s.preview, s.copy) or vim.api.nvim_get_current_win() == s.preview then return stop_gliding() end
    vim.api.nvim_win_call(s.preview, function()
      local height = vim.fn.getwininfo(s.preview)[1].height
      local left = scroll.between(s.preview, vim.fn.winsaveview(), s.target)
      -- Of a long way, only show the end.
      local steps = math.min(height, math.ceil(math.abs(left) * PART))
      if math.abs(left) <= 1 or math.abs(left) > 3 * height then
        vim.fn.winrestview(s.target)
        return stop_gliding()
      end
      -- The page can't move up with the cursor on its last row, so put it at the top.
      if left < 0 then vim.fn.winrestview({ lnum = shown_from(vim.fn.line("w0")), col = 0 }) end
      for _ = 1, steps do
        if not scroll.page(s.preview, left > 0) then
          vim.fn.winrestview(s.target)
          return stop_gliding()
        end
      end
      -- Then to its line, unless the page would have to move for that.
      local view = vim.fn.winsaveview()
      if s.target.lnum >= vim.fn.line("w0") and s.target.lnum < vim.fn.line("w$") then
        vim.api.nvim_win_set_cursor(s.preview, { s.target.lnum, 0 })
        local now = vim.fn.winline() and vim.fn.winsaveview()
        if now.topline ~= view.topline or now.topfill ~= view.topfill or now.skipcol ~= view.skipcol then
          vim.fn.winrestview(view)
        end
      end
    end)
  end))
end

-- Runs fn(height, width) in a window, with the size of its text.
local function within(win, fn)
  return vim.api.nvim_win_call(win, function()
    local info = vim.fn.getwininfo(win)[1]
    return fn(math.max(2, info.height), math.max(1, info.width - info.textoff))
  end)
end

-- Puts the preview at state.at. Scrolls there if `smooth`, or if it's already scrolling.
local function place(smooth)
  local s = state
  within(s.preview, function(height, width)
    local line = math.min(s.at.line, vim.fn.line("$"))
    local view = view_of(line, s.at.row, height, width)
    view.lnum, view.col, view.curswant, view.leftcol = shown_from(line), 0, 0, 0
    if smooth or s.glide then return glide(view) end
    vim.fn.winrestview(view)
  end)
end

-- Moves the preview to where the note is. `part` is how far down its window the line is,
-- from 0 to 1.
local function follow_editor(line, part, smooth)
  local s = state
  local before = s.at
  local v = vim.api.nvim_win_call(s.editor, vim.fn.winsaveview)
  local page = ("%d %d %d"):format(v.topline, v.topfill, v.skipcol)
  -- Moving within a line doesn't move the preview.
  if not before or before.line ~= line or before.page ~= page then
    within(s.preview, function(height, width)
      local row = math.floor(part * (height - 1) + 0.5)
      if before and before.line ~= line then
        -- Lines that are hidden or shorter here would move the page back a little while the
        -- cursor goes on. Leave it where it is then, up to a third of the window.
        local by = require("notedown.scroll").between(s.preview, s.target or vim.fn.winsaveview(),
          view_of(math.min(line, vim.fn.line("$")), row, height, width))
        if by * (line - before.line) < 0 and math.abs(by) <= height / 3 then
          row = math.max(0, math.min(height - 1, row + by))
        end
      end
      s.at = { line = line, row = row, page = page }
    end)
  end
  place(smooth)
end

-- Moves the note to where the preview is.
local function follow_preview(line, part)
  stop_gliding()
  state.at = nil
  within(state.editor, function(height, width)
    local view = view_of(line, math.floor(part * (height - 1) + 0.5), height, width)
    view.lnum, view.leftcol = line, 0
    if vim.fn.line(".") ~= line then view.col, view.curswant = 0, 0 end
    vim.fn.winrestview(view)
  end)
end

-- Moves the other window to where the current one is. `smooth` is whether the preview may
-- scroll there in steps.
local function follow(smooth)
  local s = state
  if not s or not valid(s.editor, s.note) or not valid(s.preview, s.copy) then return end
  local from = vim.api.nvim_get_current_win() == s.preview and s.preview or s.editor
  local part = within(from, function(height) return (vim.fn.winline() - 1) / (height - 1) end)
  local line = math.min(vim.api.nvim_win_get_cursor(from)[1], vim.api.nvim_buf_line_count(from == s.editor and s.copy or s.note))
  if from == s.preview then follow_preview(line, part) else follow_editor(line, part, smooth) end
end

-- Text --------------------------------------------------------------------

-- Replaces the lines of the copy that differ from the note's.
local function copy_text(s)
  local new = vim.api.nvim_buf_get_lines(s.note, 0, -1, false)
  local old = vim.api.nvim_buf_get_lines(s.copy, 0, -1, false)
  local first, last = 1, 0
  while first <= #new and first <= #old and new[first] == old[first] do first = first + 1 end
  while last < #new - first + 1 and last < #old - first + 1 and new[#new - last] == old[#old - last] do last = last + 1 end
  if first > #new and first > #old then return end
  vim.bo[s.copy].modifiable = true
  vim.api.nvim_buf_set_lines(s.copy, first - 1, #old - last, false, vim.list_slice(new, first, #new - last))
  vim.bo[s.copy].modifiable = false
end

-- Updates the preview. While a formula, drawing or heading is being typed, this waits
-- until its new image is made, and skips versions with an error. So the last good one
-- stays, and only one version is made at a time.
local function update()
  local s = state
  if not s or not s.since or not vim.api.nvim_buf_is_loaded(s.note) then return end
  s.timer:stop()
  if inserting() and vim.api.nvim_get_current_win() == s.editor then
    local at = vim.api.nvim_win_get_cursor(s.editor)
    if not require("notedown.images").ready(s.note, s.copy, at[1] - 1, at[2], s.again) then return end
  end
  s.since = nil
  copy_text(s)
  require("notedown.render").now(s.copy)
  follow(true)
end

-- Updates the preview at the next pause.
local function changed()
  local s = state
  if not s then return end
  local now = vim.uv.now()
  s.since = s.since or now
  s.timer:start(math.max(0, math.min(PAUSE, s.since + BEHIND - now)), 0, vim.schedule_wrap(update))
end

-- Windows -----------------------------------------------------------------

-- Whether windows of this size together should be beside each other.
local function wide(columns, rows, before)
  local cell = require("notedown.images.terminal").cell()
  local shape = columns * cell.width / (rows * cell.height)
  if before == nil then return shape > WIDE end
  return shape > (before and WIDE / SLACK or WIDE * SLACK)
end

-- The side of the editor that the preview is on.
local function side(beside)
  if beside then return flipped and "left" or "right" end
  return flipped and "above" or "below"
end

-- Moves the preview if the shape of the space has changed. Makes both windows the same
-- size then, or if `even`.
local function arrange(even)
  local s = state
  if not s or not valid(s.editor, s.note) or not valid(s.preview, s.copy) then return end
  local a, b = vim.fn.getwininfo(s.editor)[1], vim.fn.getwininfo(s.preview)[1]
  local columns = s.beside and a.width + b.width + 1 or a.width
  local rows = s.beside and a.height or a.height + b.height + 1
  local beside = wide(columns, rows, s.beside)
  if beside ~= s.beside then
    s.beside = beside
    vim.api.nvim_win_set_config(s.preview, { split = side(beside), win = s.editor })
  elseif not even then
    return
  end
  if beside then
    vim.api.nvim_win_set_width(s.editor, math.floor(columns / 2))
  else
    vim.api.nvim_win_set_height(s.editor, math.floor(rows / 2))
  end
end

local function set_options(win, options)
  for name, value in pairs(options) do vim.api.nvim_set_option_value(name, value, { scope = "local", win = win }) end
end

-- Goes back to one window with the note.
function M.close()
  local s = state
  if not s then return end
  stop_gliding()
  state = nil
  s.timer:close()
  vim.api.nvim_del_augroup_by_id(s.group)
  require("notedown.scroll").detach()
  if vim.api.nvim_buf_is_valid(s.note) then require("notedown.render").raw(s.note, false) end
  if vim.api.nvim_win_is_valid(s.preview) then
    set_options(s.preview, s.options)
    if vim.api.nvim_win_get_buf(s.preview) == s.copy then
      local focused = vim.api.nvim_get_current_win() == s.preview
      -- The last window can't be closed, so then the note goes there.
      if not pcall(vim.api.nvim_win_close, s.preview, true) and vim.api.nvim_buf_is_valid(s.note) then
        vim.api.nvim_win_set_buf(s.preview, s.note)
      end
      if focused and vim.api.nvim_win_is_valid(s.editor) then vim.api.nvim_set_current_win(s.editor) end
    end
  end
  if vim.api.nvim_buf_is_valid(s.copy) then vim.api.nvim_buf_delete(s.copy, { force = true }) end
end

-- Ends it if one of the windows was closed or shows something else. If the editor went
-- to another note, previews that one.
local function check()
  local s = state
  if not s or valid(s.editor, s.note) and valid(s.preview, s.copy) then return end
  local moved = valid(s.preview, s.copy) and vim.api.nvim_win_is_valid(s.editor)
    and vim.bo[vim.api.nvim_win_get_buf(s.editor)].filetype == "notedown"
  M.close()
  if moved then M.open(s.editor) end
end

-- The preview's buffer: a copy of the note that isn't a file.
local function make_copy(note)
  local copy = vim.api.nvim_create_buf(false, true)
  vim.bo[copy].bufhidden = "wipe"
  vim.bo[copy].undolevels = -1
  vim.b[copy].notedown_live = note
  -- In the same folder, where links and pictures are looked for.
  local name = vim.api.nvim_buf_get_name(note)
  if name ~= "" then pcall(vim.api.nvim_buf_set_name, copy, (name:gsub("%.nd$", "")) .. " (live).nd") end
  return copy
end

-- Makes the preview read-only, with reading mode's smooth scrolling.
local function read_only(s)
  local reading = require("notedown.reading")
  for _, key in ipairs(reading.EDIT_KEYS) do
    vim.keymap.set({ "n", "x" }, key, "<Nop>", { buffer = s.copy, desc = "Live preview: read-only" })
  end
  vim.keymap.set("n", "<Esc>", function()
    vim.cmd("nohlsearch")
    if vim.api.nvim_win_is_valid(s.editor) then vim.api.nvim_set_current_win(s.editor) end
  end, { buffer = s.copy, desc = "Live preview: back to editing" })
  local margin = vim.api.nvim_get_option_value("scrolloff", { win = s.preview })
  set_options(s.preview, reading.OPTIONS)
  require("notedown.scroll").attach(s.preview, s.copy, margin)
end

-- Opens the preview for the note in `editor`.
function M.open(editor)
  local note = vim.api.nvim_win_get_buf(editor)
  local s = { note = note, editor = editor, copy = make_copy(note), timer = assert(vim.uv.new_timer()) }
  s.again = vim.schedule_wrap(update)
  copy_text(s)

  local info = vim.fn.getwininfo(editor)[1]
  s.beside = wide(info.width, info.height)
  s.preview = vim.api.nvim_open_win(s.copy, false, { split = side(s.beside), win = editor })
  s.options = {}
  for name in pairs(require("notedown.reading").OPTIONS) do
    s.options[name] = vim.api.nvim_get_option_value(name, { scope = "local", win = s.preview })
  end
  state = s
  vim.api.nvim_win_call(s.preview, function() vim.bo[s.copy].filetype = "notedown" end)
  require("notedown.breadcrumb").update(s.preview)
  require("notedown.themes").window(s.preview)
  -- Closes the empty windows of :setwidth, which leaves more space.
  require("notedown.width").layout()
  arrange(true)
  read_only(s)

  local render = require("notedown.render")
  render.raw(note, true)
  render.everywhere(s.copy, true)
  -- Its images change the height of the page when they're ready.
  render.drawn(s.copy, function()
    if state == s and s.at and valid(s.preview, s.copy) and vim.api.nvim_get_current_win() ~= s.preview then place(false) end
  end)

  vim.api.nvim_buf_attach(note, false, {
    on_lines = function()
      if state ~= s then return true end
      changed()
    end,
    on_reload = function() if state == s then changed() end end,
  })
  s.group = vim.api.nvim_create_augroup("notedown.live", { clear = true })
  local function on(events, callback, buf)
    vim.api.nvim_create_autocmd(events, { group = s.group, buffer = buf, callback = callback })
  end
  local function moved()
    -- The cursor may have left a formula with an error.
    if s.since and not s.timer:is_active() then update() end
    follow(true)
  end
  on({ "CursorMoved", "CursorMovedI", "InsertLeave" }, moved, note)
  on("CursorMoved", function() follow(false) end, s.copy)
  on("WinScrolled", function()
    -- Not when the wheel scrolls the window the cursor isn't in.
    local win = vim.api.nvim_get_current_win()
    if (win == s.editor or win == s.preview) and vim.v.event[tostring(win)] then follow(win == s.editor) end
  end)
  on({ "WinClosed", "BufWinEnter" }, vim.schedule_wrap(check))
  on("VimResized", vim.schedule_wrap(function() arrange(true) end))
  on("WinResized", vim.schedule_wrap(function() arrange(false) end))
  -- Close the preview first, so that :q quits as usual.
  on("QuitPre", function()
    if vim.api.nvim_get_current_win() ~= s.editor then return end
    M.close()
    vim.schedule(function()
      -- It didn't quit, because of unsaved changes.
      if not state and valid(s.editor, s.note) then M.open(s.editor) end
    end)
  end)
  follow(false)
end

function M.toggle()
  local win = vim.api.nvim_get_current_win()
  local ours = state and (win == state.editor or win == state.preview)
  M.close()
  if ours then return end
  if not require("notedown.window").is_note(vim.api.nvim_win_get_buf(win)) then
    vim.notify("A live preview is for notes (.nd)", vim.log.levels.WARN)
    return
  end
  require("notedown.reading").leave()
  M.open(win)
end

-- Swaps the two windows. If there's no preview in this tab, opens one the other way around.
function M.flip()
  flipped = not flipped
  local s = state
  if not s or vim.api.nvim_win_get_tabpage(s.editor) ~= vim.api.nvim_get_current_tabpage() then return M.toggle() end
  stop_gliding()
  vim.api.nvim_win_set_config(s.preview, { split = side(s.beside), win = s.editor })
  arrange(true)
  follow(false)
end

-- Goes to the editor if this is the preview. For commands that need the note itself.
function M.to_editor()
  if state and vim.api.nvim_get_current_win() == state.preview and vim.api.nvim_win_is_valid(state.editor) then
    vim.api.nvim_set_current_win(state.editor)
  end
end

function M.setup()
  vim.api.nvim_create_user_command("Live", function(args)
    if args.args == "" then return M.toggle() end
    if args.args == "flip" then return M.flip() end
    vim.notify("It's :live or :live flip", vim.log.levels.WARN)
  end, {
    nargs = "?",
    complete = function() return { "flip" } end,
    desc = "Toggle a live preview beside the note, or flip the two",
  })
end

return M
