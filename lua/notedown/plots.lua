-- Pictures that code makes (run.lua). They go under its output as >> image blocks, and are
-- replaced by the next run's:
--
--   >> output
--   <<
--   >> image 60 "The first 100 primes"
--     images/note-plot-1f2e3d4c.png
--   <<
--
-- In Python, that's what plt.show() does with matplotlib's figures: python/notedown_plots.py
-- is the backend for it. In any language, it's the pictures the code saves in the folder
-- $NOTEDOWN_PLOTS, oldest first.
--
-- The width, side and caption you put after the tag stay for the next run's pictures. The
-- files are in the setting image_folder, named after the note and what's in them. Those that
-- the saved note doesn't have are deleted when it closes, and not before, so that undo works.

local M = {}

local TYPES = { png = true, jpg = true, jpeg = true, webp = true, gif = true, svg = true }

-- Limits: pictures for each run, and the bytes of one.
M.MOST, M.SIZE = 20, 20 * 1024 * 1024

local source = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fs.abspath(debug.getinfo(1, "S").source:sub(2)))))

-- Prepares a run whose temporary folder is `dir`. Returns the variables to give it.
function M.env(dir, filetype)
  vim.fn.mkdir(dir .. "/plots", "p")
  local env = { NOTEDOWN_PLOTS = dir .. "/plots", MPLBACKEND = "Agg" }
  if filetype == "python" then
    -- A copy, because Python writes a __pycache__ next to it.
    vim.fn.mkdir(dir .. "/python", "p")
    if vim.uv.fs_copyfile(source .. "/python/notedown_plots.py", dir .. "/python/notedown_plots.py") then
      env.MPLBACKEND = "module://notedown_plots"
      env.PYTHONPATH = dir .. "/python" .. (vim.env.PYTHONPATH and ":" .. vim.env.PYTHONPATH or "")
    end
  end
  return env
end

-- The pictures a run made: a list of { data, extension }, and how many were left out.
function M.collect(dir)
  local found, left = {}, 0
  for name, kind in vim.fs.dir(dir .. "/plots") do
    local extension = (name:match("%.(%w+)$") or ""):lower()
    local path = dir .. "/plots/" .. name
    local stat = kind == "file" and TYPES[extension] and vim.uv.fs_stat(path)
    if stat and stat.size > 0 then
      found[#found + 1] = { name = name, path = path, extension = extension, size = stat.size, time = stat.mtime }
    end
  end
  table.sort(found, function(a, b)
    if a.time.sec ~= b.time.sec then return a.time.sec < b.time.sec end
    if a.time.nsec ~= b.time.nsec then return a.time.nsec < b.time.nsec end
    return a.name < b.name
  end)
  local out = {}
  for _, picture in ipairs(found) do
    local file = #out < M.MOST and picture.size <= M.SIZE and io.open(picture.path, "rb")
    local data = file and file:read("*a")
    if file then file:close() end
    if data then out[#out + 1] = { data, picture.extension } else left = left + 1 end
  end
  return out, left
end

local function ours(path) return path:find("%-plot%-%x%x%x%x%x%x%x%x%.%w+$") ~= nil end

-- The path in an >> image block.
local function path_in(scan, block)
  for row = block.first + 1, block.last - 1 do
    local path = vim.trim(scan.lines[row + 1])
    if path ~= "" then return path end
  end
end

-- The blocks with pictures that a run put after this row, which its code or output ends on.
function M.blocks(scan, row)
  local out = {}
  while true do
    row = row + 1
    while scan.lines[row + 1] and not scan.lines[row + 1]:find("%S") do row = row + 1 end
    local block = scan.block[row]
    if not block or block.first ~= row or not block.kind.picture or not ours(path_in(scan, block) or "") then return out end
    out[#out + 1], row = block, block.last
  end
end

-- By buffer: the files made or replaced since it was opened, by path, with the note they're in.
local files = {}

local function remember(buf, note, path)
  files[buf] = files[buf] or {}
  files[buf][require("notedown.paste").at(vim.fs.dirname(note), path)] = { note = note, path = path }
end

-- Saves pictures and returns the lines for them, each indented by `space`. `before` are the
-- blocks they replace. Also returns why they couldn't be saved, or nil.
function M.lines(buf, scan, pictures, before, space)
  local note = vim.api.nvim_buf_get_name(buf)
  local lines, problem = {}, nil
  if note ~= "" then
    for _, block in ipairs(before) do remember(buf, note, path_in(scan, block)) end
  elseif #pictures > 0 then
    return lines, "save the note first, since its plots go next to it"
  end
  local images = require("notedown.config").get("image_folder"):gsub("(.)/+$", "%1")
  for i, picture in ipairs(pictures) do
    local path = ("%s/%s-plot-%s.%s"):format(images, vim.fn.fnamemodify(note, ":t:r"), vim.fn.sha256(picture[1]):sub(1, 8), picture[2])
    local full = require("notedown.paste").at(vim.fs.dirname(note), path)
    local ok, why = pcall(function()
      if vim.uv.fs_stat(full) then return end
      vim.fn.mkdir(vim.fs.dirname(full), "p")
      local file = assert(io.open(full, "wb"))
      assert(file:write(picture[1]))
      assert(file:close())
      remember(buf, note, path)
    end)
    if ok then
      local tag = before[i] and vim.trim(scan.lines[before[i].first + 1]) or ">> image"
      vim.list_extend(lines, { space .. tag, space .. require("notedown.autoindent").step() .. path, space .. "<<" })
    else
      problem = "couldn't save a plot: " .. tostring(why)
    end
  end
  return lines, problem
end

-- Deletes the files that the saved note doesn't have, when it closes.
function M.forget(buf)
  for full, file in pairs(files[buf] or {}) do
    local note = io.open(file.note, "rb")
    local text = note and note:read("*a")
    if note then note:close() end
    if text and not text:find(file.path, 1, true) then vim.uv.fs_unlink(full) end
  end
  files[buf] = nil
end

return M
