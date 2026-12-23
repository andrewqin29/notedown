-- Indenting code as it's typed in a >> block: a new line (lists.lua's Enter and o) goes in
-- after "if x:" or "{", and "}", "else" or "end" goes back out, by the rules nvim comes with
-- for the block's language.
-- They also say what to look at the line again for once it's typed, as "|" in OCaml.
--
-- Those work on a whole buffer of the language, so the code is put in one of its own, out
-- of sight, which has the language's settings but isn't of its filetype: that would start
-- language servers and the like.

local M = {}

local hidden = {} -- by filetype

local function buffer_for(filetype)
  if hidden[filetype] and vim.api.nvim_buf_is_valid(hidden[filetype]) then return hidden[filetype] end
  local buf = vim.api.nvim_create_buf(false, true)
  hidden[filetype] = buf
  local width = vim.fn.shiftwidth()
  vim.bo[buf].undolevels = -1
  vim.api.nvim_buf_call(buf, function()
    vim.bo.expandtab, vim.bo.shiftwidth, vim.bo.softtabstop, vim.bo.tabstop = true, width, width, 8
    if not filetype:find("^[%w_-]+$") then return end
    -- (its width and whether it has tabs, as nvim ships them; and what tells strings from code)
    for _, ending in ipairs({ ".vim", ".lua" }) do
      local file = vim.env.VIMRUNTIME .. "/ftplugin/" .. filetype .. ending
      if vim.uv.fs_stat(file) then pcall(vim.cmd.source, vim.fn.fnameescape(file)) end
    end
    pcall(function() vim.bo.syntax = filetype end)
    vim.b.did_indent = nil
    -- (what sets python's defaults, else loaded by the first use)
    if filetype == "python" then pcall(vim.cmd, "runtime autoload/python.vim") end
    pcall(vim.cmd, ("runtime! indent/%s.vim indent/%s.lua"):format(filetype, filetype))
  end)
  vim.b[buf].width = vim.bo[buf].shiftwidth
  return buf
end

-- The code block the row is in, not on its >> or <<.
local function block_at(row)
  for _, block in ipairs(require("notedown.blocks").scan(0).blocks) do
    if block.kind.code and block.first < row and row < block.last then return block end
  end
end

-- Whether the cursor is in a code block.
function M.here() return block_at(vim.api.nvim_win_get_cursor(0)[1] - 1) ~= nil end

-- What goes back out as soon as it's typed at the start of a line, in any language.
local OUT = {}
for word in ("else elif elsif elseif except finally rescue ensure catch end until fi done esac"):gmatch("%a+") do OUT[word] = true end

-- For a language nvim has no rules for: in after what opens something, and back out for what
-- ends it.
local OPENS = { "[%[({:=]$", "[-=]>$", "%f[%w_]do$", "%f[%w_]then$", "%f[%w_]else$", "%f[%w_]of$", "%f[%w_]where$", "%f[%w_]begin$",
  "%f[%w_]try$" }

local function plain(code, at)
  local before = vim.fn.prevnonblank(at - 1)
  if before == 0 then return 0 end
  local columns = vim.fn.indent(before)
  local text = vim.trim(code[before])
  for _, pattern in ipairs(OPENS) do
    -- (all of a Haskell file is in its module)
    if text:find(pattern) and not text:find("^module%f[^%w_]") then
      columns = columns + vim.fn.shiftwidth()
      break
    end
  end
  local typed = vim.trim(code[at])
  if typed:find("^[%]})]") or OUT[typed:match("^%a+")] then columns = columns - vim.fn.shiftwidth() end
  return math.max(columns, 0)
end

-- How far in the code's line should be, in columns, and the buffer it's in; nil if nothing says.
local function wanted(filetype, code, at)
  local buf = buffer_for(filetype)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, code)
  -- As wide as what's there already is.
  local width
  for i, line in ipairs(code) do
    local space = #line:match("^ *")
    if i ~= at and space > 1 and space <= 8 and line:find("%S") then width = math.min(width or space, space) end
  end
  vim.bo[buf].shiftwidth = width or vim.b[buf].width
  -- (python's goes in twice after a bracket, and has what closes it under what's inside, unless
  -- it's told: here it is, for this only)
  local python = filetype == "python" and vim.g.python_indent
  local once = python and type(python.open_paren) == "string" and python.open_paren:gsub("%s", "") == "shiftwidth()*2"
  if once then vim.g.python_indent = vim.tbl_extend("force", python, { open_paren = "shiftwidth()", closed_paren_align_last_line = false }) end
  local ok, columns = pcall(vim.api.nvim_buf_call, buf, function()
    vim.api.nvim_win_set_cursor(0, { at, 0 })
    if vim.bo.indentexpr ~= "" then
      vim.v.lnum = at
      return vim.api.nvim_eval(vim.bo.indentexpr)
    elseif vim.bo.lisp then
      return vim.fn.lispindent(at)
    elseif vim.bo.cindent then
      return vim.fn.cindent(at)
    end
    return plain(code, at)
  end)
  if once then vim.g.python_indent = python end
  columns = ok and tonumber(columns) or -1
  if columns >= 0 then return columns, buf end
end

-- The line last indented here: { buf, row, space (what it was given), why (what on it that was
-- for, nil for a new one), hand (what it was indented by hand to before) }.
local given

-- Indent the cursor's line, if it's code: a new one, or with typed one with something on it,
-- "again" or only further "out" than it is.
function M.line(typed)
  local row, col = unpack(vim.api.nvim_win_get_cursor(0))
  row = row - 1
  local block = block_at(row)
  if not block then return end
  local code, lines = {}, require("notedown.blocks").scan(0).lines
  for i = block.first + 1, block.last - 1 do
    -- (in a list item, without the item's spaces)
    code[#code + 1] = lines[i + 1]:sub(math.min(block.indent, #lines[i + 1]:match("^ *")) + 1)
  end
  local at = row - block.first
  -- A line left with only the spaces it was given has none.
  if not typed and at > 1 and lines[row]:find("^%s+$") then
    vim.api.nvim_buf_set_lines(0, row - 1, row, false, { "" })
    code[at - 1] = ""
  end
  local columns, buf = wanted(block.kind.code, code, at)
  local space = code[at]:match("^%s*")
  if not columns then
    -- (as it is)
    if not typed then given = { buf = vim.api.nvim_get_current_buf(), row = row + 1, space = lines[row + 1]:match("^%s*") } end
    return
  end
  local tabs = vim.bo[buf].expandtab and 0 or math.floor(columns / vim.bo[buf].tabstop)
  local new = ("\t"):rep(tabs) .. (" "):rep(columns - tabs * vim.bo[buf].tabstop)
  if not typed then given = { buf = vim.api.nvim_get_current_buf(), row = row + 1, space = (" "):rep(block.indent) .. new } end
  if new == space or typed == "out" and vim.fn.strdisplaywidth(new) >= vim.fn.strdisplaywidth(space) then return end
  local now = #lines[row + 1]:match("^%s*")
  new = (" "):rep(block.indent) .. new
  vim.api.nvim_buf_set_text(0, row, 0, row, now, { new })
  vim.api.nvim_win_set_cursor(0, { row + 1, math.max(#new, col + #new - now) })
end

-- What the language's own rules look at a line again for, once it's there: what it starts with
-- (OCaml's "|", a shell's "esac", C's "}"), and a character typed anywhere (the ")" of a shell's
-- "*)", the ":" of C's "case 1:", the ">" of an HTML tag). They say in 'indentkeys', or 'cinkeys' for those that go by 'cindent' (:help indentkeys-format).
local function keys_of(filetype)
  local bo = vim.bo[buffer_for(filetype)]
  local starts, ends = {}, {}
  local keys = bo.indentexpr == "" and bo.cindent and bo.cinkeys or bo.indentkeys
  for _, key in ipairs(vim.split((keys:gsub("\\(.)", "%1")), ",", { plain = true })) do
    local what = key:match("^0?=~?(.+)$") or key:match("^0(.+)$")
    -- (a # is a comment in many)
    if what and what ~= "#" then starts[vim.trim(what)] = true end
    local character = key:match("^<(%p)>$") or key:match("^%p$")
    if character then ends[character] = true end
  end
  return starts, ends
end

-- What of the line, as far as it's typed, it's to be looked at again for, if anything. A word
-- of the language's own counts once it's whole ("in" may become "init"): with something after
-- it, or with done, at Enter.
local function reason(text, filetype, done)
  if text:find("^[%]})]") then return text:sub(1, 1) end
  local word, after = text:match("^([%a_][%w_]*)(.?)")
  if word and OUT[word] then return word end
  local starts, ends = keys_of(filetype)
  if word and starts[word] and (after ~= "" or done) then return word end
  for size = word and 0 or math.min(3, #text), 1, -1 do
    if starts[text:sub(1, size)] then return text:sub(1, size) end
  end
  return ends[text:sub(-1)] and text:sub(-1) or nil
end

-- Indent the line again when what's typed on it starts or stops calling for that: "fi" ends a
-- block, and "final" doesn't. One indented by hand is only moved out, as that's typed and
-- nothing more, and back.
function M.again(done)
  local buf = vim.api.nvim_get_current_buf()
  local row, col = unpack(vim.api.nvim_win_get_cursor(0))
  local space, text = vim.api.nvim_get_current_line():sub(1, col):match("^(%s*)(%S.*)$")
  local block = space and block_at(row - 1)
  if not block then return end
  local why = reason(text, block.kind.code, done)
  local ours = given and given.buf == buf and given.row == row and given.space == space and given
  if ours and ours.why == why then return end
  local hand = ours and ours.hand
  if not ours then
    if not why or not vim.tbl_contains({ why, why .. " ", why .. ":" }, text) then return end
    hand = space
  end
  if hand and not why then
    vim.api.nvim_buf_set_text(0, row - 1, 0, row - 1, #space, { hand })
    given = nil
    return
  end
  M.line(hand and "out" or "again")
  given = { buf = buf, row = row, space = vim.api.nvim_get_current_line():match("^%s*"), why = why, hand = hand }
end

-- 'indentexpr' in a note: what it was, but nothing for code. (nvim-treesitter's goes by the
-- note, and would move the line again after a : or a }. The rules here can't be used from it:
-- nvim allows no changes to buffers there.)
local EXPR = "v:lua.require'notedown.indent'.expr()"

function M.expr()
  if block_at(vim.v.lnum - 1) then return -1 end
  local own = vim.b.notedown_indentexpr or ""
  return own == "" and -1 or vim.api.nvim_eval(own)
end

local function take(buf)
  local own = vim.bo[buf].indentexpr
  if own == "" or own == EXPR then return end
  vim.b[buf].notedown_indentexpr = own
  vim.bo[buf].indentexpr = EXPR
end

function M.attach(buf)
  local group = vim.api.nvim_create_augroup("notedown.indent." .. buf, { clear = true })
  vim.api.nvim_create_autocmd({ "TextChangedI", "TextChangedP" }, {
    group = group,
    buffer = buf,
    callback = function() M.again() end,
  })
  -- (once whatever sets it has)
  vim.api.nvim_create_autocmd("InsertEnter", { group = group, buffer = buf, callback = function() take(buf) end })
end

return M
