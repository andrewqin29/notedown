-- Runs code blocks. Shift-Enter in a block, or in its output, runs it, or stops it if
-- it's running. Code never runs by itself. The output goes under the block, and is
-- replaced by the next run:
--
--   >> python
--   print(6 * 7)
--   <<
--   >> output
--   42
--   <<
--
-- If the run fails, the tag says how: ">> output exit 1". Plots go under the output
-- (plots.lua).
--
-- Every block is a separate program, run in the note's folder. Compiled languages are
-- built in a temporary folder first. You can set your own commands by filetype, either
-- one or a list to run in order, in the setting `run`:
--
--   run = {
--     python = { "uv", "run", "$FILE" },
--     c = { { "clang", "-O2", "$FILE", "-o", "$OUT" }, { "$OUT" } },
--   }
--
-- $FILE is a file with the code, $DIR its folder, $OUT a path for the compiled program,
-- and $CODE the code itself. A command with neither $FILE nor $CODE gets the code as
-- input.

local M = {}

local ns = vim.api.nvim_create_namespace("notedown.run")

-- Limits: lines of output kept, bytes kept per line, and bytes of
-- output after which a run is stopped.
M.LINES, M.WIDTH, M.MOST = 200, 1000, 20 * 1024 * 1024

local function compiled(compiler, ...) return { { compiler, ... }, { "$OUT" } } end

-- Commands for each filetype. The first one that is installed is used.
local COMMANDS = {
  python = { { "python3", "-u", "-" }, { "python", "-u", "-" } },
  javascript = { { "node", "-" }, { "deno", "run", "-A", "-" }, { "bun", "run", "-" } },
  typescript = { { "deno", "run", "-A", "$FILE" }, { "bun", "run", "$FILE" }, { "tsx", "$FILE" }, { "node", "$FILE" } },
  -- Not passed as input, because commands in the script might read it.
  sh = { { "bash", "-c", "$CODE" }, { "sh", "-c", "$CODE" } },
  zsh = { { "zsh", "-c", "$CODE" } },
  fish = { { "fish", "-c", "$CODE" } },
  lua = { { "lua", "-" }, { "luajit", "-" }, { "nvim", "--clean", "-l", "$FILE" } },
  ruby = { { "ruby", "-" } },
  perl = { { "perl", "-" } },
  php = { { "php" } },
  r = { { "Rscript", "$FILE" } },
  julia = { { "julia", "$FILE" } },
  matlab = { { "octave", "--quiet", "--no-gui", "$FILE" } },
  ocaml = { { "ocaml", "$FILE" } },
  haskell = { { "runghc", "$FILE" } },
  elixir = { { "elixir", "$FILE" } },
  lisp = { { "sbcl", "--script", "$FILE" } },
  scala = { { "scala", "$FILE" } },
  dart = { { "dart", "run", "$FILE" } },
  swift = { { "swift", "$FILE" } },
  go = { { "go", "run", "$FILE" } },
  java = { { "java", "$FILE" } },
  c = { compiled("cc", "$FILE", "-I.", "-o", "$OUT", "-lm"), compiled("gcc", "$FILE", "-I.", "-o", "$OUT", "-lm"),
    compiled("clang", "$FILE", "-I.", "-o", "$OUT", "-lm") },
  cpp = { compiled("c++", "-std=c++20", "$FILE", "-I.", "-o", "$OUT"), compiled("g++", "-std=c++20", "$FILE", "-I.", "-o", "$OUT"),
    compiled("clang++", "-std=c++20", "$FILE", "-I.", "-o", "$OUT") },
  rust = { compiled("rustc", "--edition", "2021", "$FILE", "-o", "$OUT") },
  zig = { { "zig", "run", "$FILE" } },
  nim = { { "nim", "r", "--hints:off", "$FILE" } },
}
local ENDINGS = { python = "py", javascript = "js", typescript = "ts", sh = "sh", ruby = "rb", perl = "pl", r = "R", julia = "jl",
  matlab = "m", ocaml = "ml", haskell = "hs", elixir = "exs", java = "java", rust = "rs", swift = "swift" }

-- Packages. We use what's already there, and never install anything, except through uv
-- when a block asks for it:
--
--   python      the .venv in the note's folder or above it. Blocks with a "# /// script"
--               header (PEP 723) run with uv, which gets the packages listed there.
--   javascript, typescript
--               node_modules in the note's folder or above it
--   ocaml       #require "name";; as in the toplevel. Needs ocamlfind.
local function above(cwd, names, kind) return vim.fs.find(names, { path = cwd, upward = true, type = kind, limit = 1 })[1] end

-- Adapts the commands and code for that. Returns nil and a message if something is
-- missing.
local function with_packages(filetype, steps, code, cwd)
  if require("notedown.config").get("run")[filetype] then return steps, code end
  if filetype == "python" then
    if ("\n" .. code):find("\n# /// script%s*\n") then
      if vim.fn.executable("uv") == 0 then return nil, "uv isn't installed, which gets what the block depends on" end
      return { { "uv", "run", "--quiet", "--script", "-" } }, code
    end
    local own = above(cwd, { ".venv/bin/python", "venv/bin/python" })
    if own then return { { own, "-u", "-" } }, code end
  elseif filetype == "ocaml" and ("\n" .. code):find("\n%s*#require%f[%W]") and not code:find('#use%s+"topfind"') then
    if vim.fn.executable("ocamlfind") == 0 then return nil, "ocamlfind isn't installed, which #require needs" end
    -- On the same line, so that line numbers in errors stay right.
    return steps, '#use "topfind";; ' .. code
  end
  return steps, code
end

-- A hint about a missing package, based on the output, or nil.
local function missing_package(filetype, lines, code)
  local text = table.concat(lines, "\n")
  if filetype == "python" then
    local name = text:match("ModuleNotFoundError: No module named '([%w_]+)")
    if not name then return end
    if code:find("# /// script", 1, true) then return ("%s isn't among the block's dependencies"):format(name) end
    return ("%s isn't installed: list it in a # /// script header"):format(name)
  elseif filetype == "javascript" or filetype == "typescript" then
    local name = text:match("Cannot find module '([^'./][^']*)'") or text:match("Cannot find package '([^'./][^']*)'")
    return name and ("%s isn't in a node_modules by the note"):format(name)
  elseif filetype == "ocaml" then
    local name = text:match("Unbound module (%u[%w_]*)")
    if not name or vim.fn.executable("ocamlfind") == 0 then return end
    -- A package usually has the same name as its module. Only suggest it if it's
    -- installed.
    local ok, found = pcall(function() return vim.system({ "ocamlfind", "query", name:lower() }):wait(2000) end)
    return ok and found.code == 0 and ('add #require "%s";; at the top'):format(name:lower()) or nil
  end
end

-- Ask for plain text.
local ENV = { NO_COLOR = "1", TERM = "dumb" }

-- State by buffer, then by the extmark on a block's >> line: { code (as last run), stop
-- (a function, while running), started, problem (why it can't run), missing (a package
-- hint) }.
local buffers = {}

-- The commands for a filetype as a list of steps, or nil and the reason why there are
-- none.
local function command_for(filetype)
  local own = require("notedown.config").get("run")[filetype]
  local choices = own and { own } or COMMANDS[filetype]
  if not choices then return nil, "can't be run" end
  local first
  for _, choice in ipairs(choices) do
    local steps = type(choice[1]) == "table" and choice or { choice }
    if vim.fn.executable(steps[1][1]) == 1 then return steps end
    first = first or steps[1][1]
  end
  return nil, first .. " isn't installed"
end

-- Whether we have a command for the filetype, even if its program isn't installed.
function M.knows(filetype) return (require("notedown.config").get("run")[filetype] or COMMANDS[filetype]) ~= nil end

-- For :checkhealth: which languages can and can't be run.
function M.languages()
  local can, cannot = {}, {}
  local all = vim.tbl_extend("force", COMMANDS, require("notedown.config").get("run"))
  for filetype in vim.spairs(all) do
    table.insert(command_for(filetype) and can or cannot, filetype)
  end
  return can, cannot
end

-- Splits output into lines, without color codes and the like. If a line overwrites
-- itself, as progress bars do, only the final text is kept.
function M.clean(text)
  text = text:gsub("\27%][^\7\27]*[\7\27]\\?", ""):gsub("\27%[[%d;:?<=>]*[ -/]*[@-~]", ""):gsub("\27[ -/]*[0-~]", "")
  local lines = vim.split(text, "\n", { plain = true })
  if lines[#lines] == "" then lines[#lines] = nil end
  -- A line can be megabytes long, so go over it only once.
  for i, line in ipairs(lines) do
    local final = ""
    for part in line:gmatch("[^\r]+") do final = part end
    if final:find("\b", 1, true) then
      local kept = {}
      for char in final:gmatch("[%z\1-\127\192-\255][\128-\191]*") do
        if char == "\b" then kept[#kept] = nil else kept[#kept + 1] = char end
      end
      final = table.concat(kept)
    end
    -- Expand tabs, since they'd be off by the bar in front of the output.
    local parts, columns, bytes = {}, 0, 0
    for part, tab in final:gmatch("([^\t]*)(\t?)") do
      part = part:gsub("%c", "")
      columns = columns + vim.api.nvim_strwidth(part)
      if tab ~= "" then
        local spaces = 8 - columns % 8
        part, columns = part .. (" "):rep(spaces), columns + spaces
      end
      parts[#parts + 1], bytes = part, bytes + #part
      if bytes > M.WIDTH then break end
    end
    line = table.concat(parts)
    if #line > M.WIDTH then line = line:sub(1, M.WIDTH + (vim.str_utf_start(line, M.WIDTH + 1))) .. "…" end
    -- Escape << on its own line, which would end the block.
    lines[i] = line:gsub("^(%s*)<<(%s*)$", "%1\\<<%2")
  end
  return lines
end

local function thousands(n)
  local text = tostring(n)
  repeat
    local count
    text, count = text:gsub("^(%d+)(%d%d%d)", "%1,%2")
  until count == 0
  return text
end

-- Runs the steps in order. Calls done(lines, how, pictures) with the output of the last
-- step, or of the one that failed; `how` says how it failed, or is nil. Returns a function
-- that stops the run.
local function start(steps, filetype, code, cwd, done)
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  local file = dir .. "/main." .. (ENDINGS[filetype] or filetype)
  vim.fn.writefile(vim.split(code, "\n", { plain = true }), file)
  if filetype == "javascript" or filetype == "typescript" then
    -- Modules are looked for next to the file. (Deleting the folder only deletes this
    -- link.)
    local modules = above(cwd, "node_modules", "directory")
    if modules then vim.uv.fs_symlink(modules, dir .. "/node_modules") end
  end
  local values = { FILE = file, DIR = dir, OUT = dir .. "/main", CODE = code }
  local env = vim.tbl_extend("force", ENV, require("notedown.plots").env(dir, filetype))
  local process, why, finished
  local timer = assert(vim.uv.new_timer())

  -- Kills the whole process group, including anything the program started.
  local function kill(reason)
    if finished or why then return end
    why = reason
    if process then
      local pid = process.pid
      if reason == "quit" then
        -- Neovim may be closing, so do everything now.
        pcall(vim.uv.kill, -pid, "sigkill")
        vim.fn.delete(dir, "rf")
        return
      end
      pcall(vim.uv.kill, -pid, "sigterm")
      vim.defer_fn(function() if not finished then pcall(vim.uv.kill, -pid, "sigkill") end end, 500)
    end
  end

  local function finish(text, more, how)
    finished = true
    timer:stop()
    timer:close()
    local pictures, left = require("notedown.plots").collect(dir)
    vim.fn.delete(dir, "rf")
    -- Remove our temporary folder from compiler messages.
    local lines = M.clean((text:gsub(vim.pesc(dir .. "/"), "")))
    if more > 0 then lines[#lines + 1] = ("… %s more line%s"):format(thousands(more), more == 1 and "" or "s") end
    if left > 0 then lines[#lines + 1] = ("… %d more picture%s"):format(left, left == 1 and "" or "s") end
    done(lines, how, pictures)
  end

  local function step(n)
    local input = code
    local command = vim.tbl_map(function(word)
      return (word:gsub("%$(%u+)", function(name)
        if name == "FILE" or name == "CODE" then input = "" end
        return values[name]
      end))
    end, steps[n])
    if n > 1 then input = "" end
    local parts, lines, size, more = {}, 0, 0, 0
    local function read(_, data)
      if not data then return end
      size = size + #data
      if lines < M.LINES then
        local at = 0
        while lines < M.LINES do
          local to = data:find("\n", at + 1, true)
          if not to then break end
          at, lines = to, lines + 1
        end
        if lines < M.LINES then at = #data end
        -- Cuts a very long line.
        if size < M.MOST / 4 then parts[#parts + 1] = data:sub(1, at) end
        data = data:sub(at + 1)
      end
      if #data > 0 and lines >= M.LINES then
        local _, count = data:gsub("\n", "")
        more = more + count
      end
      if size > M.MOST then vim.schedule(function() kill("stopped, it printed too much") end) end
    end
    -- Merge stdout and stderr, to keep their lines in order.
    local ok, result = pcall(vim.system, vim.list_extend({ "sh", "-c", 'exec "$@" 2>&1', "sh" }, command), {
      cwd = cwd, env = env, stdin = input, stdout = read, stderr = false, detach = true,
    }, vim.schedule_wrap(function(out)
      local text = table.concat(parts)
      if why then return finish(text, more, why) end
      local failed
      if out.signal ~= 0 then
        local name = tostring(out.signal)
        for key, value in pairs(vim.uv.constants) do
          if value == out.signal and key:find("^SIG") then name = key end
        end
        failed = "crashed, " .. name
      elseif out.code ~= 0 then
        failed = n < #steps and "didn't compile" or "exit " .. out.code
      end
      if failed or n == #steps then return finish(text, more, failed) end
      step(n + 1)
    end))
    if not ok then return finish(tostring(result), 0, "didn't start") end
    process = result
  end

  local seconds = require("notedown.config").get("run_timeout")
  timer:start(math.floor(seconds * 1000), 0, vim.schedule_wrap(function()
    kill(("stopped after %d s"):format(seconds))
  end))
  step(1)
  return kill
end

-- A code block's output: the next block, if only blank lines are in between.
function M.output(scan, block)
  local row = block.last + 1
  while scan.lines[row + 1] and not scan.lines[row + 1]:find("%S") do row = row + 1 end
  local other = scan.block[row]
  return other and other.first == row and other.kind.output and other or nil
end

-- The code block that contains the row, or whose output or plots do.
local function block_at(scan, row)
  for _, block in ipairs(scan.blocks) do
    if block.kind.code and not block.kind.output then
      local output = row > block.last and M.output(scan, block)
      local last = output and output.last or block.last
      if row > last then
        local plots = require("notedown.plots").blocks(scan, last)
        last = #plots > 0 and plots[#plots].last or last
      end
      if row >= block.first and row <= last then return block end
    end
  end
end

local function code_of(scan, block) return table.concat(require("notedown.blocks").inside(scan, block), "\n") end

-- The state of each block that was run, by the row it starts on.
local function by_row(buf)
  local out = {}
  for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })) do
    local run = (buffers[buf] or {})[mark[1]]
    if run and not mark[4].invalid then out[mark[2]] = run end
  end
  return out
end

-- Writes the output and the pictures into the note, below its block.
local function put(buf, run, lines, how, pictures)
  if not vim.api.nvim_buf_is_loaded(buf) then return end
  local scan = require("notedown.blocks").scan(buf)
  local block
  for row, other in pairs(by_row(buf)) do
    if other == run then block = block_at(scan, row) end
  end
  if not block then return end -- the block was deleted
  local before = M.output(scan, block)
  -- Indented like the block (see autoindent.lua).
  local space = (" "):rep(scan.pad[block.first] + block.indent)
  local text = { space .. ">> output" .. (how and " " .. how or "") }
  for _, line in ipairs(lines) do text[#text + 1] = line == "" and "" or space .. (" "):rep(block.pad) .. line end
  text[#text + 1] = space .. "<<"
  local first, last = block.last + 1, block.last + 1
  local folds = require("notedown.folds")
  local open = before and folds.long(before.last - before.first - 1) and not folds.closed_at(buf, before.first)
  if before then first, last = before.first, before.last + 1 end
  local plots = require("notedown.plots")
  local old = plots.blocks(scan, before and before.last or block.last)
  if #old > 0 then last = old[#old].last + 1 end
  local shown, problem = plots.lines(buf, scan, pictures, old, space)
  if problem then vim.notify("notedown: " .. problem, vim.log.levels.WARN) end
  vim.list_extend(text, shown)
  if not vim.deep_equal(vim.list_slice(scan.raw, first + 1, last), text) then
    local modifiable = vim.bo[buf].modifiable
    vim.bo[buf].modifiable = true -- the note may be in reading mode by now
    vim.api.nvim_buf_set_lines(buf, first, last, false, text)
    vim.bo[buf].modifiable = modifiable
    require("notedown.locked").accept(buf)
    folds.close(buf, first, folds.long(#lines) and not open)
  end
end

-- Text to show after the first line of a block, such as "running 3s", as { text, group
-- } by row. It isn't part of the note. If the note shows as typed (`raw`), only what a run
-- is doing, or why it can't start.
function M.notes(buf, raw)
  local out = {}
  if buf == 0 then buf = vim.api.nvim_get_current_buf() end
  if not buffers[buf] or not next(buffers[buf]) then return out end
  local scan = require("notedown.blocks").scan(buf)
  local runs = by_row(buf)
  for _, block in ipairs(scan.blocks) do
    local run = runs[block.first]
    if run and run.stop then
      out[block.first] = { (" · running %ds"):format((vim.uv.now() - run.started) / 1000), "NotedownRunning" }
    elseif run and run.problem then
      out[block.first] = { " · ✗ " .. run.problem, "NotedownError" }
    elseif run and not raw then
      local output = code_of(scan, block) ~= run.code and M.output(scan, block)
      if output then out[output.first] = { " · code has changed", "NotedownOutputLabel" } end
      if not output and run.missing then
        output = M.output(scan, block)
        if output then out[output.first] = { " · " .. run.missing, "NotedownOutputLabel" } end
      end
    end
  end
  return out
end

-- Whether to show the hint "shift+enter to run" for the block starting on this row.
function M.ready(buf, row)
  if not vim.bo[buf].modifiable then return false end
  if not buffers[buf] or not next(buffers[buf]) then return true end
  local run = by_row(buf)[row]
  return not (run and (run.stop or run.problem))
end

local shown = vim.api.nvim_create_namespace("notedown.run.shown")

function M.draw(buf)
  vim.api.nvim_buf_clear_namespace(buf, shown, 0, -1)
  local render = require("notedown.render")
  if not render.enabled then return end
  for row, note in pairs(M.notes(buf, not render.shows(buf))) do
    local line = vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or ""
    -- Inline, because Neovim draws nothing after the end of a folded line.
    vim.api.nvim_buf_set_extmark(buf, shown, row, #line, { virt_text = { note }, virt_text_pos = "inline", priority = 5000 })
  end
end

-- Runs or stops the code block the cursor is in. False if it isn't in one.
function M.toggle()
  local buf = vim.api.nvim_get_current_buf()
  local scan = require("notedown.blocks").scan(buf)
  local block = block_at(scan, vim.api.nvim_win_get_cursor(0)[1] - 1)
  if not block then return false end
  local run = by_row(buf)[block.first]
  if run and run.stop then
    run.stop("stopped")
    return true
  end
  if not vim.bo[buf].modifiable then
    vim.notify("notedown: the note is read-only, so code can't be run in it", vim.log.levels.WARN)
    return true
  end

  buffers[buf] = buffers[buf] or {}
  if not run then
    local id = vim.api.nvim_buf_set_extmark(buf, ns, block.first, 0, {
      end_row = block.first, end_col = #scan.raw[block.first + 1], invalidate = true,
    })
    run = {}
    buffers[buf][id] = run
  end
  local folder = vim.fs.dirname(vim.api.nvim_buf_get_name(buf))
  local cwd = folder and vim.fn.isdirectory(folder) == 1 and folder or vim.fn.getcwd()
  local code = code_of(scan, block)
  local steps, problem = command_for(block.kind.code)
  local program = code
  if steps then
    steps, program = with_packages(block.kind.code, steps, code, cwd)
    if not steps then problem = program end
  end
  run.problem = problem
  local draw = function() require("notedown.render").now(buf) end
  if not steps then
    draw()
    return true
  end
  run.code, run.missing = code, nil
  run.started = vim.uv.now()
  local ticking = assert(vim.uv.new_timer())
  run.stop = start(steps, block.kind.code, program, cwd, function(lines, how, pictures)
    ticking:stop()
    ticking:close()
    run.stop = nil
    if not vim.api.nvim_buf_is_loaded(buf) then return end
    run.missing = how and missing_package(block.kind.code, lines, code) or nil
    put(buf, run, lines, how, pictures)
    require("notedown.render").now(buf)
  end)
  -- Starts after a moment, so that quick runs don't show it.
  ticking:start(200, 1000, vim.schedule_wrap(function()
    if run.stop and vim.api.nvim_buf_is_loaded(buf) then draw() end
  end))
  return true
end

local function stop_all(buf)
  for _, run in pairs(buffers[buf] or {}) do
    if run.stop then run.stop("quit") end
  end
  buffers[buf] = nil
  require("notedown.plots").forget(buf)
end

M.detach = stop_all

function M.attach(buf)
  vim.keymap.set("n", "<S-CR>", function()
    if not M.toggle() then require("notedown.links").otherwise("<S-CR>") end
  end, { buffer = buf, desc = "Run the code block, or stop it" })
end

function M.setup()
  local group = vim.api.nvim_create_augroup("notedown.run", { clear = true })
  vim.api.nvim_create_autocmd("BufUnload", { group = group, callback = function(event) stop_all(event.buf) end })
  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = group,
    callback = function()
      for buf in pairs(buffers) do stop_all(buf) end
    end,
  })
end

return M
