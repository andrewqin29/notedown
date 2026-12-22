-- The images made (convert.lua), and the PDFs and diagrams they're drawn from, kept in DIR so a note opens with them at once. The
-- ones shown longest ago are deleted when they take more than LIMIT.
--
-- When a file was last shown is its modification time, set as it's shown: many
-- systems don't keep when one was last read. One deleted is made again when it's next
-- needed.

local M = {}

M.DIR = vim.fn.stdpath("cache") .. "/notedown"

-- In bytes, on the disk.
M.LIMIT = 20 * 1024 * 1024

-- How long after an image is made to look at the size, in ms, for others being made
-- to be done too; how often one that's showing is marked as shown, and how old a file
-- left by an nvim that was stopped while making an image is, in seconds.
local WAIT, AGAIN, LEFT = 5000, 600, 24 * 60 * 60

-- Whether a name in DIR is an image, or a file made on the way to one: anything
-- else isn't touched.
local function kind_of(name)
  if name:find("^%l+%-%x+%.png$") or name:find("^%l+%-%x+%.pdf$") then return "image" end
  if name:find("^%l+%-%x+%-%d+[%d.-]*%.[%l.]+$") then return "work" end
end

local shown = {} -- by path: when it was last marked

-- Called when the image is shown. (One that's the user's own file isn't in DIR.)
function M.used(path)
  local now = os.time()
  if vim.fs.dirname(path) ~= M.DIR or now - (shown[path] or 0) < AGAIN then return end
  shown[path] = now
  vim.uv.fs_utime(path, now, now)
end

-- Delete the images shown longest ago until the rest are within LIMIT.
function M.clean()
  local images, total, now = {}, 0, os.time()
  for name, type in vim.fs.dir(M.DIR) do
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

-- Clean up soon: called when an image has been made, and when the first note opens.
local timer
function M.clean_soon()
  timer = timer or assert(vim.uv.new_timer())
  timer:start(WAIT, 0, vim.schedule_wrap(M.clean))
end

return M
