-- All the tests, by several nvims at once: they mostly wait (renders, typed
-- keys), so side by side they take a fraction of the time. Each spec file has
-- an nvim of its own, as what one leaves behind can fail another.

local M = {}

local SPLIT = { scroll_spec = true, lists_spec = true } -- an nvim for each test
-- Those that take longest go first, so none is left running alone at the end.
local FIRST = { "scroll_spec", "window_spec", "run_spec", "images_spec", "render_spec", "autoindent_spec", "live_spec",
  "locked_spec", "reading_spec", "indent_spec", "folds_spec", "lists_spec" }
local LIMIT = 120 -- seconds for one nvim

-- What each nvim runs: { file, only (the test's number in it), count }.
local function parts(tests)
  local count, files = {}, {}
  for _, test in ipairs(tests) do
    if not count[test.file] then files[#files + 1] = test.file end
    count[test.file] = (count[test.file] or 0) + 1
  end
  local rank = {}
  for i, file in ipairs(files) do rank[file] = #FIRST + i end
  for i, file in ipairs(FIRST) do rank[file] = i end
  table.sort(files, function(a, b) return rank[a] < rank[b] end)
  local out = {}
  for _, file in ipairs(files) do
    if SPLIT[file] then
      for i = 1, count[file] do out[#out + 1] = { file = file, only = i, count = 1 } end
    else
      out[#out + 1] = { file = file, count = count[file] }
    end
  end
  return out
end

-- Twice the cores, up to 8, and fewer when there's little memory (about 60 MB each).
local function default_jobs()
  local memory = math.floor(vim.uv.get_available_memory() / 60e6)
  return math.min(8, 2 * vim.uv.available_parallelism(), math.max(2, memory))
end

function M.run(tests, jobs)
  local root = require("tests.t").root
  local todo, failed, passed, running = parts(tests), {}, 0, 0
  jobs = math.max(1, jobs or default_jobs())
  local next_part

  local function done(part, result, late)
    -- (the last such line, and not the end: images are cleared as nvim quits)
    local ok, bad = result.stdout:match(".*\n(%d+) passed, (%d+) failed\n")
    passed = passed + (tonumber(ok) or 0)
    local fails = result.stdout:match("\n(FAIL .*)\n%d+ passed")
    if fails then failed[#failed + 1] = fails end
    -- One that hung, crashed or didn't run them all.
    if tonumber(ok or 0) + tonumber(bad or 0) ~= part.count or (result.code ~= 0) ~= (fails ~= nil) then
      failed[#failed + 1] = ("FAIL %s%s: %s, exit code %d, signal %d\n%s"):format(part.file, part.only and " " .. part.only or "",
        late and ("not done in %d s"):format(LIMIT) or "it didn't run all its tests", result.code, result.signal,
        (result.stdout .. result.stderr):gsub("\r", ""):sub(-2000))
    end
    running = running - 1
    next_part()
  end

  function next_part()
    while running < jobs and #todo > 0 do
      local part = table.remove(todo, 1)
      running = running + 1
      local cmd = { vim.v.progpath, "--headless", "--clean", "-u", root .. "/tests/run.lua", "--", "--worker", part.file }
      if part.only then cmd[#cmd + 1] = tostring(part.only) end
      local late, timer = false, vim.uv.new_timer()
      local process = vim.system(cmd, { cwd = root, env = { XDG_CACHE_HOME = vim.fn.tempname() } }, vim.schedule_wrap(function(result)
        timer:close()
        done(part, result, late)
      end))
      timer:start(LIMIT * 1000, 0, function()
        late = true
        process:kill("sigkill")
      end)
    end
    if running > 0 then return end
    if #failed > 0 then io.stdout:write("\n" .. table.concat(failed, "\n")) end
    io.stdout:write(("\n%d passed, %d failed\n"):format(passed, #tests - passed))
    vim.cmd((#failed == 0 and passed == #tests) and "qa!" or "cquit 1")
  end
  next_part()
end

return M
