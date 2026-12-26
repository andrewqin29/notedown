-- Folds proofs, examples, problems and code output to their first line. Enter inside
-- one folds it, and Enter on the folded line opens it (links.lua). Only long outputs
-- start folded.
--
-- These are Neovim's own folds. It draws a folded line with our marks on it, except
-- virtual lines and anything at its end. So while folded, a title shows as normal text
-- instead of an image, followed by the number of lines folded.
--
-- Neovim asks for the fold level of each line right after a change, before we've read
-- the note again. We answer with the old levels, shifted along with the text, and have
-- it ask again if the new levels turn out different.

local M = {}

-- Whether an output with this many lines starts folded.
function M.long(count) return count > require("notedown.config").get("fold_output") end

local ns = vim.api.nvim_create_namespace("notedown.folds")
local EXPR = "v:lua.require'notedown.folds'.level()"

-- State by buffer: levels ('foldexpr' for each line), tick (changedtick they're for),
-- list (from M.list) and closed (the outermost closed folds in the last drawn window,
-- each { first, last, fold }).
local buffers = {}

-- The note's folds in order, outer ones first: { first, last, count, proof, output }.
-- Rows start from 0.
function M.list(buf)
  local list = {}
  for _, block in ipairs(require("notedown.blocks").scan(buf).blocks) do
    -- An empty output has nothing to fold.
    if block.kind.folds and not (block.kind.output and block.last == block.first + 1) then
      list[#list + 1] = { first = block.first, last = block.last, count = block.last - block.first - 1,
        proof = block.kind.proof and block or nil, output = block.kind.output }
    end
  end
  table.sort(list, function(a, b) return a.first < b.first end)
  return list
end

-- The value of 'foldexpr' for each line.
local function levels(list, count)
  local out, open, at = {}, {}, 1
  for row = 0, count - 1 do
    while #open > 0 and open[#open].last < row do open[#open] = nil end
    local starts = false
    while list[at] and list[at].first == row do
      open[#open + 1], at, starts = list[at], at + 1, true
    end
    out[row + 1] = (starts and ">" or "") .. #open
  end
  return out
end

function M.level()
  local buf = vim.api.nvim_get_current_buf()
  local state = buffers[buf]
  if not state then return "0" end
  -- Asked before the first draw. This happens when a session restores its closed folds.
  if not state.tick then
    state.tick, state.list = vim.api.nvim_buf_get_changedtick(buf), M.list(buf)
    state.levels = levels(state.list, vim.api.nvim_buf_line_count(buf))
    state.restored = vim.g.SessionLoad == 1
  end
  return state.levels[vim.v.lnum] or "0"
end

-- Shifts the levels when lines are added or removed.
local function moved(state, row, col, old, new)
  local at = col > 0 and row + 2 or row + 1
  local list = state.levels
  if new > old then
    local level = (list[at - 1] or "0"):gsub(">", "")
    local count, by = #list, new - old
    for i = count, at, -1 do list[i + by] = list[i] end
    for i = at, at + by - 1 do list[i] = level end
  elseif old > new then
    local count, by = #list, old - new
    for i = at, count do list[i] = list[i + by] end
  end
end

local function local_option(win, name, value)
  vim.api.nvim_set_option_value(name, value, { scope = "local", win = win })
end

-- Sets the window's fold options.
local function set_options(win)
  local wo = vim.wo[win]
  if wo.diff then return end
  if wo.foldexpr ~= EXPR then
    local_option(win, "foldexpr", EXPR)
    local_option(win, "foldmethod", "expr")
    local_option(win, "foldlevel", 99)
    local_option(win, "foldenable", true) -- off in some configs
    local_option(win, "foldminlines", 0)
  end
  -- Empty means that the line itself is shown. Checked separately, because a restored
  -- session brings back the other options but not this one.
  if wo.foldtext ~= "" then local_option(win, "foldtext", "") end
  -- No dots after the line, and no background color.
  for name, value in pairs({ fillchars = "fold: ", winhighlight = "Folded:NotedownFolded" }) do
    if not wo[name]:find(value, 1, true) then
      local_option(win, name, wo[name] .. (wo[name] == "" and "" or ",") .. value)
    end
  end
end

-- Gives a window that no longer shows a note its own options back.
function M.reset(win)
  local wo = vim.wo[win]
  if wo.foldexpr == EXPR then
    for _, name in ipairs({ "foldexpr", "foldmethod", "foldlevel", "foldenable", "foldminlines", "foldtext" }) do
      local_option(win, name, vim.go[name])
    end
  end
  for name, value in pairs({ fillchars = "fold: ", winhighlight = "Folded:NotedownFolded" }) do
    local parts = vim.tbl_filter(function(part) return part ~= value end, vim.split(wo[name], ",", { plain = true, trimempty = true }))
    local_option(win, name, table.concat(parts, ","))
  end
end

-- The window's closed folds, in the form of state.closed.
local function read_closed(win, state)
  local closed = {}
  vim.api.nvim_win_call(win, function()
    local after = -1
    for _, fold in ipairs(state.list) do
      if fold.first > after and vim.fn.foldclosed(fold.first + 1) == fold.first + 1 then
        after = vim.fn.foldclosedend(fold.first + 1) - 1
        closed[#closed + 1] = { first = fold.first, last = after, fold = fold }
      end
    end
  end)
  return closed
end

local function same(a, b)
  if #a ~= #b then return false end
  for i, fold in ipairs(a) do
    if fold.first ~= b[i].first or fold.last ~= b[i].last then return false end
  end
  return true
end

-- The closed fold containing the row, in the last drawn window.
function M.closed_at(buf, row)
  for _, fold in ipairs(buffers[buf] and buffers[buf].closed or {}) do
    if row >= fold.first and row <= fold.last then return fold end
  end
end

-- Makes Neovim ask for all the levels again. That can open a closed fold that is now
-- inside another, so close those again.
local function look_again(before, new)
  local closed = {}
  for line, level in ipairs(before) do
    if level:find(">") and new[line] and new[line]:find(">") and vim.fn.foldclosed(line) == line then
      closed[#closed + 1] = line
    end
  end
  local_option(0, "foldmethod", "expr")
  for _, line in ipairs(closed) do
    if vim.fn.foldclosed(line) == -1 then vim.cmd(line .. "foldclose") end
  end
end

-- Called by render.lua before drawing. Updates the folds after a change, and notes
-- which are closed in `win`.
function M.update(buf, win)
  local state = buffers[buf]
  if not state then return end
  local tick = vim.api.nvim_buf_get_changedtick(buf)
  local before, changed = state.levels, false
  if state.tick ~= tick then
    state.list = M.list(buf)
    local new = levels(state.list, vim.api.nvim_buf_line_count(buf))
    changed = not vim.deep_equal(new, before)
    state.tick = tick
    if changed then state.levels = new end
  end
  for _, w in ipairs(vim.fn.win_findbuf(buf)) do
    set_options(w)
    if changed and vim.wo[w].foldmethod == "expr" then
      vim.api.nvim_win_call(w, function() look_again(before, state.levels) end)
    end
  end
  -- The first time a window shows the note, fold long outputs, unless a session
  -- restored its folds.
  for _, w in ipairs(vim.fn.win_findbuf(buf)) do
    if vim.w[w].notedown_folded ~= buf and vim.wo[w].foldmethod == "expr" then
      vim.w[w].notedown_folded = buf
      for _, fold in ipairs(state.list) do
        if fold.output and M.long(fold.count) and not state.restored then M.close_in(w, fold.first, true) end
      end
    end
  end
  state.restored = nil
  state.closed = read_closed(win, state)
end

-- Closes or opens the fold starting on the row, in one window.
function M.close_in(win, row, close)
  vim.api.nvim_win_call(win, function()
    if (vim.fn.foldclosed(row + 1) == row + 1) == close then return end
    pcall(vim.cmd, (row + 1) .. (close and "foldclose" or "foldopen"))
  end)
end

-- Does that in every window showing the buffer. Used by run.lua, right after it changes
-- the output.
function M.close(buf, row, close)
  if not buffers[buf] then return end
  local wins = vim.fn.win_findbuf(buf)
  if #wins == 0 then return end
  M.update(buf, wins[1])
  for _, win in ipairs(wins) do M.close_in(win, row, close) end
end

-- Called by render.lua after drawing. Adds the number of folded lines and a proof's □
-- to folded lines. `rendered` is false when the note shows as typed.
function M.draw(buf, rendered)
  local state = buffers[buf]
  if not state then return end
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  if not require("notedown.render").enabled then return end
  for _, closed in ipairs(state.closed) do
    local count, proof = closed.fold.count, closed.fold.proof
    if count > 0 then
      -- Inline, because Neovim draws nothing after the end of a folded line.
      local line = vim.api.nvim_buf_get_lines(buf, closed.first, closed.first + 1, false)[1]
      vim.api.nvim_buf_set_extmark(buf, ns, closed.first, #line, {
        virt_text = { { (closed.fold.output and " · %d line%s" or " … %d line%s"):format(count, count == 1 and "" or "s"), "NotedownFold" } },
        virt_text_pos = "inline",
        hl_mode = "combine",
      })
    end
    if proof and rendered then
      vim.api.nvim_buf_set_extmark(buf, ns, closed.first, 0, {
        virt_text = { { require("notedown.theorems").END .. " ", proof.kind.fg } },
        virt_text_pos = "right_align",
      })
    end
  end
end

-- Opens the fold on the cursor's line, or closes the innermost one around it. False if
-- there's none.
function M.toggle()
  local buf = vim.api.nvim_get_current_buf()
  local state = buffers[buf]
  if not state then return false end
  M.update(buf, vim.api.nvim_get_current_win())
  local line = vim.fn.line(".")
  if vim.fn.foldclosed(line) ~= -1 then
    vim.cmd("normal! zo")
  else
    local folds = vim.iter(state.list):any(function(fold)
      return fold.first < line and fold.last >= line - 1
    end)
    if not folds then return false end
    local_option(0, "foldenable", true)
    if vim.fn.foldclosed(line) == -1 then vim.cmd("normal! zc") end
  end
  require("notedown.render").now(buf)
  return true
end

-- Starts folding in a note. Called by render.lua.
function M.attach(buf)
  if buffers[buf] then return end
  buffers[buf] = { levels = {}, list = {}, closed = {} }
  vim.api.nvim_buf_attach(buf, false, {
    on_bytes = function(_, _, _, row, col, _, old, _, _, new)
      local state = buffers[buf]
      if not state then return true end
      moved(state, row, col, old, new)
    end,
    on_reload = function()
      if buffers[buf] then buffers[buf].tick = nil end
    end,
  })
  -- Neovim has no event for opening or closing a fold, so check after each key.
  vim.api.nvim_create_autocmd("SafeState", {
    group = vim.api.nvim_create_augroup("notedown.folds." .. buf, { clear = true }),
    callback = function()
      local state = buffers[buf]
      if not state or vim.api.nvim_get_current_buf() ~= buf
        or vim.api.nvim_buf_get_changedtick(buf) ~= state.tick then
        return
      end
      if not same(read_closed(0, state), state.closed) then require("notedown.render").now(buf) end
    end,
  })
end

function M.detach(buf)
  buffers[buf] = nil
  pcall(vim.api.nvim_del_augroup_by_name, "notedown.folds." .. buf)
end

function M.setup()
  -- A search opens the fold it lands in only if Enter was typed directly. commands.lua maps
  -- Enter, so do it here.
  vim.api.nvim_create_autocmd("CmdlineLeave", {
    group = vim.api.nvim_create_augroup("notedown.folds", { clear = true }),
    pattern = { "/", "\\?" },
    callback = function()
      if vim.v.event.abort or not (vim.o.foldopen:find("search") or vim.o.foldopen:find("all")) then return end
      vim.schedule(function()
        if vim.fn.mode(true) == "n" and vim.fn.foldclosed(".") ~= -1 then vim.cmd("normal! zv") end
      end)
    end,
  })
end

return M
