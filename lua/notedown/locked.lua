-- Makes the output of a code block read-only, since it's what the code really printed.
-- It can still be copied, folded, and deleted as a whole.
--
-- Neovim can't lock part of a buffer. Instead, an edit to an output is reverted right
-- after it's made, before the screen is drawn, keeping what the edit did elsewhere.
-- Undo and redo are allowed, since they only restore earlier outputs.
--
-- An >> output with no runnable code above it is ordinary text, and isn't locked.

local M = {}

M.MESSAGE = "output is read-only, shift+enter runs it again"

-- For each buffer, the note as last checked: { lines, outputs (the locked ones, as {
-- first, last } rows), last, now (undotree's seq_last and seq_cur), modified (whether it
-- differed from the file) }.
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
  return outputs, scan.raw
end

local function state_of(buf, lines, outputs)
  local tree = vim.api.nvim_buf_call(buf, vim.fn.undotree)
  return { lines = lines, outputs = outputs, last = tree.seq_last, now = tree.seq_cur, modified = vim.bo[buf].modified }
end

-- Records the note's current text as correct.
function M.accept(buf)
  if not buffers[buf] then return end
  local outputs, lines = find(buf)
  buffers[buf] = state_of(buf, lines, outputs)
end

-- The range of lines that differ: { from, to, new }, where `to` and `new` are the ends
-- (exclusive) in the old and new lines. nil if nothing changed.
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

-- Given an edit that touched outputs, returns the lines to have instead, or nil to allow
-- the edit. `old` and `new` are the lines before and after it. `locked` has the part of
-- each output that's in `old`, in order: { from, to, whole }, for lines from + 1 to `to`,
-- and whether that's all of it.
local function mended(old, new, locked)
  local count, whole = 0, true
  for _, part in ipairs(locked) do count, whole = count + part.to - part.from, whole and part.whole end
  -- Allow deleting whole outputs.
  if whole and #old - #new >= count then return end
  -- Allow removing trailing spaces, as formatters do.
  if #old == #new and vim.deep_equal(vim.tbl_map(trimmed, old), vim.tbl_map(trimmed, new)) then return end
  if #old == #new then
    local out = vim.list_slice(new)
    for _, part in ipairs(locked) do
      for i = part.from + 1, part.to do out[i] = old[i] end
    end
    return out
  end
  -- We can't tell which lines are which, so also keep what's between the outputs.
  local from, to = locked[1].from, locked[#locked].to
  local before, after = {}, {}
  if #new == 1 then
    -- Lines were joined, or a deletion ran from the middle of one line to another.
    if from > 0 then before = { trimmed(shared(old[1], new[1])) } end
    if to < #old then after = { shared(old[#old], new[1], true) } end
  elseif from > 0 or to < #old then
    before = new
  end
  return vim.list_extend(vim.list_extend(before, vim.list_slice(old, from + 1, to)), after)
end

-- Reverts what the last edit did to outputs. Returns whether there was anything to
-- revert.
local function mend(buf, state, lines)
  local touched = false
  local hunks = vim.diff(table.concat(state.lines, "\n") .. "\n", table.concat(lines, "\n") .. "\n", { result_type = "indices" })
  -- Convert to rows from 0 with exclusive ends. An insertion has from == to.
  for i, hunk in ipairs(hunks) do
    local a, an, b, bn = unpack(hunk)
    a, b = an == 0 and a or a - 1, bn == 0 and b or b - 1
    hunks[i] = { from = a, to = a + an, new = b, new_to = b + bn }
  end
  -- The changes to revert, last one first: { from, to, new, new_to, outputs }. Each has
  -- all the hunks that touch an output, and all the outputs that those touch.
  local edits = {}
  for i = #state.outputs, 1, -1 do
    local output = state.outputs[i]
    local first, last = output.first, output.last + 1
    local edit
    for _, hunk in ipairs(hunks) do
      local touches = hunk.from < last and hunk.to > first or hunk.from == hunk.to and hunk.from > first and hunk.from < last
      if touches then
        edit = edit or { from = hunk.from, new = hunk.new, outputs = { output } }
        edit.to, edit.new_to = hunk.to, hunk.new_to
      end
    end
    local later = edits[#edits]
    if edit and later and edit.to > later.from then
      later.from, later.new = edit.from, edit.new
      table.insert(later.outputs, 1, output)
    elseif edit then
      edits[#edits + 1] = edit
    end
  end
  for _, edit in ipairs(edits) do
    local old, new = vim.list_slice(state.lines, edit.from + 1, edit.to), vim.list_slice(lines, edit.new + 1, edit.new_to)
    local first, last = edit.outputs[1].first, edit.outputs[1].last + 1
    local put, from, to
    if #edit.outputs == 1 and edit.from == first and edit.to == first + 1 and #new == 0 then
      -- Its >> line was deleted, so delete the rest too.
      put, from, to = {}, edit.new, edit.new + last - first - 1
    else
      put = mended(old, new, vim.tbl_map(function(output)
        return { from = math.max(0, output.first - edit.from), to = math.min(edit.to, output.last + 1) - edit.from,
          whole = edit.from <= output.first and edit.to > output.last }
      end, edit.outputs))
      from, to = edit.new, edit.new_to
      touched = touched or put ~= nil
    end
    if put then
      vim.api.nvim_buf_call(buf, function() pcall(vim.cmd, "undojoin") end)
      vim.api.nvim_buf_set_lines(buf, from, to, false, put)
    end
  end
  return touched
end

local function say() vim.api.nvim_echo({ { M.MESSAGE, "Comment" } }, false, {}) end

-- Compares the note with the last check, and reverts edits to outputs. `typing` is for
-- insert mode, where all the typing counts as one change.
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
  -- Undo and redo move seq_cur without adding a new change.
  local new = state_of(buf, lines, state.outputs)
  if not typing and new.last == state.last and new.now ~= state.now then return M.accept(buf) end
  local touches = false
  for _, output in ipairs(state.outputs) do
    touches = touches or change.from <= output.last and change.to > output.first
      or change.from == change.to and change.from > output.first and change.from <= output.last
  end
  if touches and vim.bo[buf].modifiable then
    if mend(buf, state, lines) then vim.schedule(say) end
    if not state.modified and vim.deep_equal(vim.api.nvim_buf_get_lines(buf, 0, -1, false), state.lines) then
      vim.bo[buf].modified = false
    end
    M.accept(buf)
  elseif touches or not typing then
    M.accept(buf)
  else
    -- The outputs only moved, so shift them rather than parse the note on every key.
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

function M.detach(buf) buffers[buf] = nil end

function M.attach(buf)
  buffers[buf] = {}
  M.accept(buf)
  local group = vim.api.nvim_create_augroup("notedown.locked." .. buf, { clear = true })
  local function on(events, callback) vim.api.nvim_create_autocmd(events, { group = group, buffer = buf, callback = callback }) end
  on({ "TextChanged", "InsertLeave" }, function() check(buf, false) end)
  on({ "TextChangedI", "TextChangedP" }, function() check(buf, true) end)
  -- A command that edits and saves, such as :s/a/b/ | w, saves before TextChanged.
  on("BufWritePre", function() check(buf, require("notedown.util").is_typing()) end)
  on("BufWritePost", function() buffers[buf].modified = vim.bo[buf].modified end)
  on("InsertEnter", function()
    -- By now, o has already added its line.
    check(buf, true)
    if not here(buf) then return end
    vim.cmd("stopinsert")
    say()
  end)
  -- The file may have been reloaded while it wasn't shown.
  on({ "BufEnter", "BufReadPost", "FileChangedShellPost" }, function() M.accept(buf) end)
  on("BufUnload", function() buffers[buf] = nil end)
end

return M
