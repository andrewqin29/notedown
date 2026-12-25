-- Reads the start of PNG files: whether it's one, its size and its density.

local M = {}

local SIGNATURE = "\137PNG\r\n\26\n"

-- How much to read. The density comes before the pixels, but other parts can come before it.
local START = 4096

local function start_of(path, bytes)
  local file = io.open(path, "rb")
  if not file then return nil end
  local data = file:read(bytes)
  file:close()
  return data and vim.startswith(data, SIGNATURE) and data or nil
end

-- The 4-byte number at a position (from 1).
local function number(data, at)
  local a, b, c, d = data:byte(at, at + 3)
  return ((a * 256 + b) * 256 + c) * 256 + d
end

function M.is_png(path) return start_of(path, #SIGNATURE) ~= nil end

-- A PNG's width and height in pixels, or nil if it isn't one.
function M.size(path)
  local data = start_of(path, 24)
  if not data or #data < 24 then return nil end
  return number(data, 17), number(data, 21)
end

-- Its density: pixels per unit, and whether the unit is a metre. Without that unit, it's only
-- the shape of the pixels. nil if it has none.
function M.density(path)
  local data = start_of(path, START)
  if not data then return nil end
  local at = data:find("pHYs", 1, true)
  local pixels = data:find("IDAT", 1, true) or #data
  if not at or at >= pixels or at + 12 > #data then return nil end
  return number(data, at + 4), data:byte(at + 12) == 1
end

return M
