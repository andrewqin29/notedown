-- Indents code in >> blocks while typing. A new line after "if x:" or "{" is indented,
-- and typing "}", "else" or "end" moves the line back out.
--
-- This uses the indent rules that come with Neovim for each language. They only work on
-- a whole buffer of that language, so we copy the code into a hidden one. Its
-- 'filetype' isn't set, since that would start language servers.

local M = {}

local hidden = {} -- buffers by filetype

local function buffer_for(filetype)
  if hidden[filetype] and vim.api.nvim_buf_is_valid(hidden[filetype]) then return hidden[filetype] end
  local buf = vim.api.nvim_create_buf(false, true)
  hidden[filetype] = buf
  -- The indent for languages that Neovim has none for. 'shiftwidth' is for the note's text.
  local width = vim.bo.tabstop
  vim.bo[buf].undolevels = -1
  vim.api.nvim_buf_call(buf, function()
    vim.bo.expandtab, vim.bo.shiftwidth, vim.bo.softtabstop, vim.bo.tabstop = true, width, width, 8
    if not filetype:find("^[%w_-]+$") then return end
    -- Neovim's own settings for the language: indent width, tabs, and syntax, which
    -- some rules use to recognize strings.
    for _, ending in ipairs({ ".vim", ".lua" }) do
      local file = vim.env.VIMRUNTIME .. "/ftplugin/" .. filetype .. ending
      if vim.uv.fs_stat(file) then pcall(vim.cmd.source, vim.fn.fnameescape(file)) end
    end
    pcall(function() vim.bo.syntax = filetype end)
    vim.b.did_indent = nil
    -- Load python's defaults now, since otherwise the first use would.
    if filetype == "python" then pcall(vim.cmd, "runtime autoload/python.vim") end
    pcall(vim.cmd, ("runtime! indent/%s.vim indent/%s.lua"):format(filetype, filetype))
  end)
  vim.b[buf].width = vim.bo[buf].shiftwidth
  return buf
end

-- The innermost block containing the row, not counting its >> and << lines. And the spaces
-- before what's in it: those of the list item it's in, and those that autoindent.lua adds.
local function around(row)
  local scan = require("notedown.blocks").scan(0)
  for _, block in ipairs(scan.blocks) do
    if block.first < row and row < block.last then
      local margin = (" "):rep(block.left + block.indent)
      if block.pad == 0 and not table.concat(scan.lines, "", block.first + 2, block.last):find("%S") then
        margin = margin .. require("notedown.autoindent").step()
      end
      return block, margin
    end
  end
end

-- The same if it's a code block.
local function block_at(row)
  local block, margin = around(row)
  if block and block.kind.code then return block, margin end
end

-- Whether the cursor is in a code block.
function M.here() return block_at(vim.api.nvim_win_get_cursor(0)[1] - 1) ~= nil end

-- Words that move a line back out when it starts with them, in any language.
local OUT = {}
for word in ("else elif elsif elseif except finally rescue ensure catch end until fi done esac"):gmatch("%a+") do OUT[word] = true end

-- For languages Neovim has no rules for: indent after a line that ends with one of
-- these.
local OPENS = { "[%[({:=]$", "[-=]>$", "%f[%w_]do$", "%f[%w_]then$", "%f[%w_]else$", "%f[%w_]of$", "%f[%w_]where$", "%f[%w_]begin$",
  "%f[%w_]try$" }

local function plain(code, at)
  local before = vim.fn.prevnonblank(at - 1)
  if before == 0 then return 0 end
  local columns = vim.fn.indent(before)
  local text = vim.trim(code[before])
  for _, pattern in ipairs(OPENS) do
    -- Haskell code isn't indented under its module line.
    if text:find(pattern) and not text:find("^module%f[^%w_]") then
      columns = columns + vim.fn.shiftwidth()
      break
    end
  end
  local typed = vim.trim(code[at])
  if typed:find("^[%]})]") or OUT[typed:match("^%a+")] then columns = columns - vim.fn.shiftwidth() end
  return math.max(columns, 0)
end

-- The indent the line should have, in columns, and the hidden buffer. nil if unknown.
local function wanted(filetype, code, at)
  local buf = buffer_for(filetype)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, code)
  -- Use the same indent width as the existing code.
  local width
  for i, line in ipairs(code) do
    local space = #line:match("^ *")
    if i ~= at and space > 1 and space <= 8 and line:find("%S") then width = math.min(width or space, space) end
  end
  vim.bo[buf].shiftwidth = width or vim.b[buf].width
  -- By default, python's rules indent twice after an open bracket. Change that to once
  -- while we ask, unless the user has their own setting.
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

-- The line we indented last: { buf, row, space (the indent we gave it), why (the text
-- that caused it, nil for a new line), hand (the user's own indent before that) }.
local given

-- Indents the cursor's line if it's in a code block. `typed` is nil for a new line. For
-- one with text it's "again", or "out" to only allow less indent.
function M.line(typed)
  local row, col = unpack(vim.api.nvim_win_get_cursor(0))
  row = row - 1
  local block, margin = block_at(row)
  if not block then return end
  local scan = require("notedown.blocks").scan(0)
  local code, lines = require("notedown.blocks").inside(scan, block), scan.raw
  local at = row - block.first
  -- Remove the spaces we gave the line above if it was left empty.
  if not typed and at > 1 and lines[row]:find("^%s+$") then
    vim.api.nvim_buf_set_lines(0, row - 1, row, false, { "" })
    code[at - 1] = ""
  end
  local columns, buf = wanted(block.kind.code, code, at)
  local space = code[at]:match("^%s*")
  if not columns then
    -- No rule: leave it as it is.
    if not typed then given = { buf = vim.api.nvim_get_current_buf(), row = row + 1, space = lines[row + 1]:match("^%s*") } end
    return
  end
  local tabs = vim.bo[buf].expandtab and 0 or math.floor(columns / vim.bo[buf].tabstop)
  local new = ("\t"):rep(tabs) .. (" "):rep(columns - tabs * vim.bo[buf].tabstop)
  if not typed then given = { buf = vim.api.nvim_get_current_buf(), row = row + 1, space = margin .. new } end
  if new == space or typed == "out" and vim.fn.strdisplaywidth(new) >= vim.fn.strdisplaywidth(space) then return end
  local now = #lines[row + 1]:match("^%s*")
  new = margin .. new
  vim.api.nvim_buf_set_text(0, row, 0, row, now, { new })
  vim.api.nvim_win_set_cursor(0, { row + 1, math.max(#new, col + #new - now) })
end

-- The text that makes a language's rules re-indent a line. `starts` has what a line can
-- start with, such as "|" in OCaml or "esac" in shell. `ends` has characters that count
-- anywhere, such as ":" in C. From 'indentkeys', or 'cinkeys' for languages that use
-- 'cindent' (see :help indentkeys-format).
local function keys_of(filetype)
  local bo = vim.bo[buffer_for(filetype)]
  local starts, ends = {}, {}
  local keys = bo.indentexpr == "" and bo.cindent and bo.cinkeys or bo.indentkeys
  for _, key in ipairs(vim.split((keys:gsub("\\(.)", "%1")), ",", { plain = true })) do
    local what = key:match("^0?=~?(.+)$") or key:match("^0(.+)$")
    -- Skip "#", which starts a comment in many languages.
    if what and what ~= "#" then starts[vim.trim(what)] = true end
    local character = key:match("^<(%p)>$") or key:match("^%p$")
    if character then ends[character] = true end
  end
  return starts, ends
end

-- The part of the typed text that calls for re-indenting the line, if any. A keyword
-- only counts once it's complete, since "in" could become "init". That's when something
-- follows it, or when `done` is set, on Enter.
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

-- Re-indents the line when the typed text starts or stops calling for it: "fi" ends a
-- block, but "final" doesn't. A line the user indented by hand is only ever moved out.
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

-- 'indentexpr' for notes. It keeps the previous one, except in code blocks and indented ones.
-- There, nvim-treesitter's would undo our indent, since it only knows markdown. So a line keeps
-- what it has from the one above, and is at least as far in as the block's text. We can't use
-- our rules for code here, because Neovim doesn't allow changing buffers in 'indentexpr'.
local EXPR = "v:lua.require'notedown.indent'.expr()"

function M.expr()
  local block, margin = around(vim.v.lnum - 1)
  if block and (block.kind.code or #margin > 0) then
    return vim.fn.indent(vim.v.lnum) < #margin and #margin or -1
  end
  local own = vim.b.notedown_indentexpr or ""
  return own == "" and -1 or vim.api.nvim_eval(own)
end

-- Called before a line is added, because by then other plugins have set theirs. On InsertEnter
-- too, but with o and O that's after the line was added.
function M.take(buf)
  local own = vim.bo[buf].indentexpr
  if own == EXPR then return end
  vim.b[buf].notedown_indentexpr = own
  vim.bo[buf].indentexpr = EXPR
  -- Only for new lines. By default typing } or else uses it too, which turns tabs into spaces.
  vim.bo[buf].indentkeys = "!^F,o,O"
end

-- Puts back the buffer's own, unless a new filetype has set it already.
function M.detach(buf)
  if vim.bo[buf].indentexpr == EXPR then
    vim.bo[buf].indentexpr = vim.b[buf].notedown_indentexpr or ""
    vim.bo[buf].indentkeys = vim.go.indentkeys
  end
  vim.b[buf].notedown_indentexpr = nil
end

function M.attach(buf)
  local group = vim.api.nvim_create_augroup("notedown.indent." .. buf, { clear = true })
  vim.api.nvim_create_autocmd({ "TextChangedI", "TextChangedP" }, {
    group = group,
    buffer = buf,
    callback = function() M.again() end,
  })
  vim.api.nvim_create_autocmd("InsertEnter", { group = group, buffer = buf, callback = function() M.take(buf) end })
end

return M
