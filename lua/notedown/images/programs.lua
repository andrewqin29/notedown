-- Runs the programs that make images, a few at a time.

local M = {}

-- How many programs can run at once, and how long each may take (ms).
local AT_ONCE, TIMEOUT = math.max(3, math.min(6, math.floor(vim.uv.available_parallelism() / 2))), 30000

-- `continued` has the next steps of images that are already being made. They go before those
-- in `queue`, so that the first images of a note don't wait for a step of all the others.
local running, queue, continued = 0, {}, {}
local resumed -- the coroutine that a finished program has just continued

local function start_next()
  while running < AT_ONCE and (#continued > 0 or #queue > 0) do
    running = running + 1
    table.remove(#continued > 0 and continued or queue, 1)()
  end
end

-- Why a program couldn't run, by coroutine: it isn't installed, or it took too long.
local stopped = setmetatable({}, { __mode = "k" })
-- Keep LaTeX from breaking lines in its log.
local ENV = { max_print_line = "1000", error_line = "254", half_error_line = "238" }

-- Runs a program and waits for it. Call it from a coroutine. Returns whether it
-- succeeded, its output, its errors, and why it couldn't run, if so.
function M.run(command, cwd)
  local co = coroutine.running()
  local function done(result)
    running = running - 1
    if result.missing then
      stopped[co] = "needs " .. command[1] .. ", which isn't installed"
    elseif result.code == 124 then
      stopped[co] = ("%s took longer than %d seconds"):format(command[1], TIMEOUT / 1000)
    end
    resumed = co
    local ok, err = coroutine.resume(co, result.code == 0, result.stdout or "", result.stderr or "", stopped[co])
    resumed = nil
    start_next()
    assert(ok, err)
  end
  local list = co == resumed and continued or queue
  list[#list + 1] = function()
    local ok = pcall(vim.system, command, { cwd = cwd, timeout = TIMEOUT, env = ENV }, vim.schedule_wrap(done))
    if not ok then vim.schedule(function() done({ code = -1, missing = true }) end) end -- not installed
  end
  vim.schedule(start_next)
  return coroutine.yield()
end

-- Why a program of this coroutine couldn't run, if so.
function M.stopped() return stopped[coroutine.running()] end

-- Runs ImageMagick with these arguments, which can be in tables. Returns whether it succeeded.
function M.magick(...)
  return (M.run(vim.iter({ "magick", ... }):flatten():totable()))
end

-- Deletes the temporary files of an image, which start with `base`.
function M.clean(base)
  for _, ext in ipairs({ ".tex", ".pdf", ".aux", ".log", ".mmd", ".json", ".browser.json", ".data", ".drawn.png", ".part.png" }) do vim.uv.fs_unlink(base .. ext) end
end

return M
