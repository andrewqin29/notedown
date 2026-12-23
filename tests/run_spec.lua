-- Running code blocks (run.lua), with sh, which is everywhere, and commands made of it.
local t = require("tests.t")
local run = require("notedown.run")

local function lines() return vim.api.nvim_buf_get_lines(0, 0, -1, false) end

local function press(line, key)
  vim.api.nvim_win_set_cursor(0, { line, 0 })
  t.keys(key or "<S-CR>")
end

-- Until nothing's running.
local function finish()
  for _ = 1, 200 do
    t.wait(20)
    local busy = false
    for _, note in pairs(run.notes(0)) do busy = busy or note[1]:find("running") ~= nil end
    if not busy then break end
  end
  t.settle()
end

local function ran(note, line)
  t.open(note)
  press(line)
  finish()
  return vim.list_slice(lines(), 1, #lines() - 1)
end

t.test("Shift-Enter runs a block, its output under it, replaced by the next run's", function()
  t.eq(ran({ ">> sh", "echo a; echo b >&2; echo c", "<<", "text" }, 2),
    { ">> sh", "echo a; echo b >&2; echo c", "<<", ">> output", "a", "b", "c", "<<", "text" })
  vim.api.nvim_buf_set_lines(0, 1, 2, false, { "echo d" })
  t.settle()
  t.ok(run.notes(0)[3][1]:find("code has changed"))
  press(5) -- (in the output)
  finish()
  t.eq(vim.list_slice(lines(), 1, 7), { ">> sh", "echo d", "<<", ">> output", "d", "<<", "text" })
  t.eq(run.notes(0), {})
  vim.cmd("undo")
  t.eq(lines()[5], "a", "u takes it back")
end)

t.test("elsewhere Shift-Enter is nvim's, and nothing runs on opening a note", function()
  local note = { ">> sh", "echo a", "<<", "", "text", ">> note", "x", "<<" }
  t.open(note)
  for _, line in ipairs({ 5, 7 }) do press(line) end
  finish()
  t.eq(vim.list_slice(lines(), 1, 8), note)
end)

t.test("how a run failed is after its tag", function()
  t.eq(ran({ ">> sh", "echo a; exit 3", "<<" }, 1)[4], ">> output exit 3")
  t.eq(ran({ ">> sh", "kill -SEGV $$", "<<" }, 1)[4], ">> output crashed, SIGSEGV")
  t.eq(vim.list_slice(ran({ ">> sh", "true", "<<" }, 1), 4), { ">> output", "<<" })
end)

t.test("in list items and callouts, indented as the block is; a << is escaped", function()
  t.eq(vim.list_slice(ran({ "- a", "  >> sh", "  echo '<<'; echo; echo b", "  <<", "- c" }, 3), 5),
    { "  >> output", "  \\<<", "", "  b", "  <<", "- c" })
  t.eq(vim.list_slice(ran({ ">> proof", ">> sh", "echo a", "<<", "b", "<<" }, 3), 5), { ">> output", "a", "<<", "b", "<<" })
end)

t.test("stopped, by Shift-Enter or for how long it takes, with all it started", function()
  local mark = vim.fn.tempname()
  t.open({ ">> sh", "echo a; (sleep 1; touch " .. mark .. ") & sleep 20", "<<" })
  press(2)
  t.wait(300)
  t.ok(run.notes(0)[0][1]:find("running"))
  t.keys("<S-CR>")
  finish()
  t.eq({ lines()[4], lines()[5] }, { ">> output stopped", "a" })
  t.wait(900)
  t.eq(vim.fn.filereadable(mark), 0)
  local before = run.TIMEOUT
  run.TIMEOUT = 200
  t.eq(ran({ ">> sh", "sleep 20", "<<" }, 1)[4], ">> output stopped after 0 s")
  run.TIMEOUT = before
end)

t.test("a long output is cut short, and starts folded", function()
  local out = ran({ ">> sh", "i=0; while [ $i -lt 1500 ]; do echo $i; i=$((i+1)); done", "<<", "text" }, 1)
  t.eq(#out, 4 + 200 + 1 + 2)
  t.eq({ out[204], out[205], out[206], out[207] }, { "199", "… 1,300 more lines", "<<", "text" })
  t.eq({ vim.fn.foldclosed(5), vim.fn.foldclosedend(5) }, { 4, 206 })
  t.eq(t.body()[3], "▸ output · 201 lines")
  -- opened, it stays open when run again
  press(4, "<CR>")
  t.eq(vim.fn.foldclosed(5), -1)
  vim.api.nvim_buf_set_lines(0, 1, 2, false, { "i=9; while [ $i -lt 99 ]; do echo $i; i=$((i+1)); done" })
  press(1)
  finish()
  t.eq({ lines()[5], vim.fn.foldclosed(5) }, { "9", -1 })
  vim.cmd("silent write")
  local path = vim.api.nvim_buf_get_name(0)
  vim.cmd("bwipeout")
  vim.cmd.edit(path)
  t.settle()
  t.eq(vim.fn.foldclosed(5), 4, "when the note opens")
end)

t.test("an output shows in gray after a line, with a word on how it went", function()
  t.open({ ">> output", "a", "", "b", "<<", "", ">> output exit 1", "c", "<<", "", ">> output", "<<" })
  t.eq(vim.list_slice(t.body(), 1, 8), { "│ output · enter to fold", "│ a", "│", "│ b", "", "│ ✗ output · exit 1 · enter to fold", "│ c", "" })
  t.eq(t.body()[9], "│ output · nothing printed")
end)

t.test("commands: a language's own, a compiler's, one that isn't there", function()
  vim.g.notedown_run = {
    python = { "sh", "-c", 'tr a-z A-Z < "$1"', "sh", "$FILE" },
    c = { { "sh", "-c", 'grep -q main "$1" || { echo "$1:1: no main"; exit 1; }; echo "echo made" > "$2"; chmod +x "$2"', "sh", "$FILE", "$OUT" },
      { "sh", "$OUT" } },
    rust = { "no-such-compiler" },
  }
  t.eq(ran({ ">> python", "hi", "<<" }, 1)[5], "HI")
  t.eq(ran({ ">> c", "main", "<<" }, 1)[5], "made")
  t.eq(vim.list_slice(ran({ ">> c", "x", "<<" }, 1), 4), { ">> output didn't compile", "main.c:1: no main", "<<" })
  t.eq(#ran({ ">> rust", "x", "<<" }, 1), 3)
  t.eq(run.notes(0)[0][1], " · ✗ no-such-compiler isn't installed")
  ran({ ">> json", "{}", "<<" }, 1)
  t.eq(run.notes(0)[0][1], " · ✗ can't be run")
  vim.g.notedown_run = nil
end)

t.test("a block that can be run says how, but not while it runs or in reading mode", function()
  t.open({ ">> sh", "sleep 0.5", "<<", "", ">> json", "{}", "<<", "", "text" })
  local function label() return t.body()[1]:gsub("^%W+", "") .. "" end
  t.cursor(9)
  t.eq(label(), "sh · shift+enter to run")
  t.ok(not t.body()[4]:find("shift"), "json isn't run")
  press(2)
  t.wait(300)
  t.eq(label(), "sh · running 0s")
  finish()
  t.eq(label(), "sh · shift+enter to run")
  vim.cmd("Read")
  t.settle()
  t.eq(label(), "sh")
  vim.cmd("Read")
  t.settle()
  t.eq(label(), "sh · shift+enter to run")
end)

t.test("it runs in the note's folder, with nothing to read", function()
  local out = ran({ ">> sh", "pwd; cat; echo end", "<<" }, 1)
  t.eq({ vim.uv.fs_realpath(out[5]), out[6] }, { vim.uv.fs_realpath(vim.fs.dirname(vim.api.nvim_buf_get_name(0))), "end" })
end)

t.test("packages: a .venv over the note, node_modules, a block's own, and what's missing", function()
  local function note(code, make)
    t.open(code)
    local dir = vim.fs.dirname(vim.api.nvim_buf_get_name(0))
    if make then make(dir) end
    press(1)
    finish()
    return lines(), dir
  end
  local function program(path, text)
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    vim.fn.writefile(text, path)
    vim.uv.fs_chmod(path, 493)
  end
  t.eq(note({ ">> python", "x", "<<" }, function(dir) program(dir .. "/.venv/bin/python", { "#!/bin/sh", "echo own" }) end)[5], "own")
  local path = vim.env.PATH
  local bin = vim.fn.tempname()
  program(bin .. "/uv", { "#!/bin/sh", 'echo "$@"' })
  program(bin .. "/ocaml", { "#!/bin/sh", 'head -1 "$1"; echo "Error: Unbound module Stdio"; exit 2' })
  program(bin .. "/ocamlfind", { "#!/bin/sh", '[ "$2" = stdio ]' })
  -- (one that lists what it's given, and fails)
  program(bin .. "/node", { "#!/bin/sh", "echo \"Cannot find module 'nope'\"; [ -z \"$1\" ] || [ \"$1\" = - ] || ls $(dirname \"$1\")/node_modules; exit 1" })
  vim.env.PATH = bin .. ":" .. path
  t.eq(note({ ">> python", "# /// script", '# dependencies = ["a"]', "# ///", "<<" })[7], "run --quiet --script -")
  t.eq(note({ ">> ocaml", '#require "stdio";;', "<<" })[5], '#use "topfind";; #require "stdio";;')
  note({ ">> ocaml", "open Stdio", "<<" })
  t.eq(run.notes(0)[3][1], ' · add #require "stdio";; at the top')
  note({ ">> javascript", "x", "<<" })
  t.eq(run.notes(0)[3][1], " · nope isn't in a node_modules by the note")
  vim.g.notedown_run = nil
  if vim.fn.executable("deno") + vim.fn.executable("bun") + vim.fn.executable("tsx") == 0 then
    local out, dir = note({ ">> typescript", "x", "<<" }, function(dir) vim.fn.mkdir(dir .. "/node_modules/foo", "p") end)
    t.eq(out[6], "foo")
    t.eq(vim.fn.isdirectory(dir .. "/node_modules/foo"), 1, "still there")
  end
  vim.env.PATH = path
end)

t.test("a block deleted while it runs has no output, and a moved one its own", function()
  t.open({ ">> sh", "sleep 0.3; echo a", "<<", "text" })
  press(1)
  vim.api.nvim_buf_set_lines(0, 0, 3, false, {})
  t.wait(500)
  t.eq(lines(), { "text", "" })
  t.open({ ">> sh", "sleep 0.3; echo a", "<<", "text" })
  press(1)
  vim.api.nvim_buf_set_lines(0, 0, 0, false, { "above", ">> sh", "x", "<<" })
  finish()
  t.eq(vim.list_slice(lines(), 7, 11), { "<<", ">> output", "a", "<<", "text" })
end)

t.test("what's printed, without a terminal's codes", function()
  t.eq(run.clean("\27[31mred\27[0m\r\n10%\r50%\rdone\na\tb\nab\bc\n"), { "red", "done", "a       b", "ac" })
  t.eq(run.clean(""), {})
  local long = run.clean(("é"):rep(900))[1]
  t.ok(#long <= run.WIDTH + 3 and vim.fn.strchars(long) == #long / 2 - 0.5 and long:find("…$"), #long)
end)
