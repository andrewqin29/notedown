-- Keeps finished images on disk in DIR, with the PDFs and diagrams they're made from,
-- so that notes open quickly. When they take up more than LIMIT, the ones shown longest
-- ago are deleted. If they're needed again, they're made again.
--
-- We set a file's modification time whenever it's shown, since many systems don't
-- record when a file was last read.

local M = {}

M.DIR = vim.fn.stdpath("cache") .. "/notedown"

-- In bytes on disk.
M.LIMIT = 128 * 1024 * 1024

-- WAIT: how long after making an image to check the size (ms), so that a batch is
-- checked once. AGAIN: how often to update the time of an image being shown (seconds).
-- LEFT: the age at which unfinished files, left by a Neovim that was closed, are
-- deleted (seconds).
local WAIT, AGAIN, LEFT = 5000, 600, 24 * 60 * 60

-- Whether a file in DIR is a finished image or an unfinished one. We don't touch
-- others.
local function kind_of(name)
  if name:find("^%l+%-%x+%.png$") or name:find("^%l+%-%x+%.pdf$") then return "image" end
  if name:find("^%l+%-%x+%-%d+[%d.-]*%.[%l.]+$") then return "work" end
end

local shown = {} -- when each path's time was last updated

-- Called when an image is shown. Ignores the user's own files, which aren't in DIR.
function M.used(path)
  local now = os.time()
  if vim.fs.dirname(path) ~= M.DIR or now - (shown[path] or 0) < AGAIN then return end
  shown[path] = now
  vim.uv.fs_utime(path, now, now)
end

-- Deletes the images shown longest ago until the rest fit in LIMIT.
function M.clean()
  local images, total, now = {}, 0, os.time()
  for name, type in vim.fs.dir(M.DIR) do
    -- A folder that LaTeX ran in.
    if type == "directory" and name:find("^%l+%-%x+%-%d+%.tex$") then
      local stat = vim.uv.fs_stat(M.DIR .. "/" .. name)
      if stat and now - stat.mtime.sec > LEFT then vim.fn.delete(M.DIR .. "/" .. name, "rf") end
    end
    local kind = type == "file" and kind_of(name)
    local path = M.DIR .. "/" .. name
    local stat = kind and vim.uv.fs_stat(path)
    if stat and kind == "work" then
      if now - stat.mtime.sec > LEFT then vim.uv.fs_unlink(path) end
    elseif stat then
      local size = math.max(stat.size, (stat.blocks or 0) * 512)
      images[#images + 1] = { path = path, size = size, time = stat.mtime.sec + stat.mtime.nsec / 1e9 }
      total = total + size
    end
  end
  if total <= M.LIMIT then return end
  table.sort(images, function(a, b) return a.time < b.time end)
  for _, image in ipairs(images) do
    if total <= M.LIMIT then return end
    if vim.uv.fs_unlink(image.path) then total = total - image.size end
    shown[image.path] = nil
  end
end

-- Runs clean() after WAIT. Called when an image is made, and when the first note opens.
local timer
function M.clean_soon()
  timer = timer or assert(vim.uv.new_timer())
  timer:start(WAIT, 0, vim.schedule_wrap(M.clean))
end

return M
