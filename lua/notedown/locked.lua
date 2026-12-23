-- A code block's output can't be edited: it's what the code printed (run.lua). It can be
-- moved through, copied, folded, and deleted whole, by its >> line or with what's around it.
--
-- Nvim can't lock a part of a buffer, so a change to an output is put back as soon as it's
-- made, before it's drawn, and insert mode doesn't start in one. What the same change did
-- elsewhere stays. Undo and redo are let through: they bring back what an output was.
--
-- An output with no code over it that could be run is the note's own text, and isn't locked.

local M = {}

M.MESSAGE = "output is read-only, shift+enter runs it again"

-- By buffer, the note when it was last looked at: { lines, outputs (the locked ones: { first,
-- last }, rows), last and now (nvim's numbers of the last change, and of the one undone to) }.
local buffers = {}

local function find(buf)
  local run, scan = require("notedown.run"), require("notedown.blocks").scan(buf)
  local outputs = {}
  for _, block in ipairs(scan.blocks) do
    if block.kind.code and not block.kind.output and run.knows(block.kind.code) then
      local output = run.output(scan, block)
      if output then outputs[#outputs + 1] = { first = output.first, last = output.last } end
    end
  end
  return outputs, scan.lines
end

local function state_of(buf, lines, outputs)
  local tree = vim.api.nvim_buf_call(buf, vim.fn.undotree)
  return { lines = lines, outputs = outputs, last = tree.seq_last, now = tree.seq_cur }
end

-- Take the note as it is.
function M.accept(buf)
  if not buffers[buf] then return end
  local outputs, lines = find(buf)
  buffers[buf] = state_of(buf, lines, outputs)
end

-- The rows from the first that's different to the last: { from, to, new } , the row after the
-- last in the old lines and in the new ones. Nil if none is.
local function changed(old, new)
  local from, to, new_to = 0, #old, #new
  while from < to and from < new_to and old[from + 1] == new[from + 1] do from = from + 1 end
  while to > from and new_to > from and old[to] == new[new_to] do to, new_to = to - 1, new_to - 1 end
  if from < to or from < new_to then return { from = from, to = to, new = new_to } end
end

local function shared(a, b, from_end)
  if from_end then a, b = a:reverse(), b:reverse() end
  local n = 0
  while n < #a and n < #b and a:byte(n + 1) == b:byte(n + 1) do n = n + 1 end
  local text = a:sub(1, n)
  return from_end and text:reverse() or text
end

local function trimmed(line) return (line:gsub("%s+$", "")) end

-- What the lines are to be where a change touched an output, or nil to let it be. old and new
-- are what it replaced and what with; the output is lines from + 1 to to of old, all of whole
-- if it lies in it.
local function mended(old, new, from, to, output)
  local inside = vim.list_slice(old, from + 1, to)
  -- Deleted, all of it.
  if #inside == #output and #old - #new >= #output then return end
  -- Only spaces at the ends of lines: what tidies a note as it's written does that.
  if #old == #new and vim.deep_equal(vim.tbl_map(trimmed, old), vim.tbl_map(trimmed, new)) then return end
  local before, after = {}, {}
  if #old == #new then
    before, after = vim.list_slice(new, 1, from), vim.list_slice(new, to + 1)
  elseif #new == 1 then
    -- (lines joined, or a part of one to a part of another deleted)
    if from > 0 then before = { trimmed(shared(old[1], new[1])) } end
    if to < #old then after = { shared(old[#old], new[1], true) } end
  elseif from > 0 or to < #old then
    before = new
  end
  return vim.list_extend(vim.list_extend(before, inside), after)
end

-- Put back what the last change did to outputs. Whether it did anything to one.
local function mend(buf, state, lines)
  local touched = false
  local hunks = vim.diff(table.concat(state.lines, "\n") .. "\n", table.concat(lines, "\n") .. "\n", { result_type = "indices" })
  -- (rows from 0, the row after the last; none of the old lines is an insertion before from)
  for i, hunk in ipairs(hunks) do
    local a, an, b, bn = unpack(hunk)
    a, b = an == 0 and a or a - 1, bn == 0 and b or b - 1
    hunks[i] = { from = a, to = a + an, new = b, new_to = b + bn }
  end
  for i = #state.outputs, 1, -1 do
    local output = state.outputs[i]
    local first, last = output.first, output.last + 1
    -- All that touched it, as one.
    local whole
    for _, hunk in ipairs(hunks) do
      local touches = hunk.from < last and hunk.to > first or hunk.from == hunk.to and hunk.from > first and hunk.from < last
      if touches then
        whole = whole or { from = hunk.from, new = hunk.new }
        whole.to, whole.new_to = hunk.to, hunk.new_to
      end
    end
    if whole then
      local old, new = vim.list_slice(state.lines, whole.from + 1, whole.to), vim.list_slice(lines, whole.new + 1, whole.new_to)
      local put, from, to
      if whole.from == first and whole.to == first + 1 and #new == 0 then
        -- Its >> line deleted: all of it is.
        put, from, to = {}, whole.new, whole.new + last - first - 1
      else
        local text = vim.list_slice(state.lines, first + 1, last)
        put = mended(old, new, math.max(0, first - whole.from), math.min(whole.to, last) - whole.from, text)
        from, to = whole.new, whole.new_to
        touched = touched or put ~= nil
      end
      if put then
        vim.api.nvim_buf_call(buf, function() pcall(vim.cmd, "undojoin") end)
        vim.api.nvim_buf_set_lines(buf, from, to, false, put)
      end
    end
  end
  return touched
end

local function say() vim.api.nvim_echo({ { M.MESSAGE, "Comment" } }, false, {}) end

-- See what changed since it was last looked at, and put outputs back. typing: in insert mode,
-- where one change goes on for as long as it does.
local function check(buf, typing)
  local state = buffers[buf]
  if not state then return end
  if #state.outputs == 0 then
    if not typing then M.accept(buf) end
    return
  end
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local change = changed(state.lines, lines)
  if not change then return end
  -- (undo and redo make no new change)
  local new = state_of(buf, lines, state.outputs)
  if not typing and new.last == state.last and new.now ~= state.now then return M.accept(buf) end
  local touches = false
  for _, output in ipairs(state.outputs) do
    touches = touches or change.from <= output.last and change.to > output.first
      or change.from == change.to and change.from > output.first and change.from <= output.last
  end
  if touches and vim.bo[buf].modifiable then
    if mend(buf, state, lines) then say() end
    M.accept(buf)
  elseif touches or not typing then
    M.accept(buf)
  else
    -- (they've only moved: no need to read the note again at each key)
    local by = #lines - #state.lines
    for _, output in ipairs(state.outputs) do
      if output.first >= change.to then output.first, output.last = output.first + by, output.last + by end
    end
    buffers[buf] = new
  end
end

-- Whether the cursor is in a locked output.
local function here(buf)
  local row = vim.api.nvim_win_get_cursor(0)[1] - 1
  for _, output in ipairs(buffers[buf] and buffers[buf].outputs or {}) do
    if row >= output.first and row <= output.last then return true end
  end
  return false
end

function M.attach(buf)
  buffers[buf] = {}
  M.accept(buf)
  local group = vim.api.nvim_create_augroup("notedown.locked." .. buf, { clear = true })
  local function on(events, callback) vim.api.nvim_create_autocmd(events, { group = group, buffer = buf, callback = callback }) end
  on({ "TextChanged", "InsertLeave" }, function() check(buf, false) end)
  on({ "TextChangedI", "TextChangedP" }, function() check(buf, true) end)
  on("InsertEnter", function()
    -- (o has added its line by now)
    check(buf, true)
    if not here(buf) then return end
    vim.cmd("stopinsert")
    say()
  end)
  -- (changed while it was in no window you were in, by a program that reloads it)
  on({ "BufEnter", "BufReadPost", "FileChangedShellPost" }, function() M.accept(buf) end)
  on("BufUnload", function() buffers[buf] = nil end)
end

return M
