-- Keeps track of this session's images: each one's PNG file (convert.lua), its size,
-- and whether the terminal has it. An image shown in several places is only made once,
-- but is sent once for each size. (Placements could have different sizes, but their
-- number would have to be the underline color, which Neovim only sends for underlined
-- text.)
--
-- When you zoom the terminal, every image has to be made again. Until all are ready,
-- the old ones are shown stretched, and then all are swapped at once (M.swapped). While
-- the size is still changing, no new ones are made (M.hold).

local cache = require("notedown.images.cache")
local convert = require("notedown.images.convert")
local terminal = require("notedown.images.terminal")

local M = {}

-- The most image data the terminal should keep, in bytes (4 per pixel). Above this, the
-- images shown longest ago are deleted from it. Ghostty's own limit is 320 MB.
M.LIMIT = 200 * 1024 * 1024

-- Image ids have 24 bits, because a color holds them. The first 10 are from our process
-- id, since other Neovims may use the same terminal, and the rest count up. They start
-- at 8192 because snacks.nvim makes its ids the same way, starting at 30.
local pid = vim.fn.getpid()
local BASE = bit.lshift(bit.band(bit.bxor(pid, bit.rshift(pid, 5), bit.rshift(pid, 10)), 0x3ff), 14) + 8192

-- By key (convert.lua):
--
--   file, kind
--   state          "making", "ready" or "failed"
--   problem        why it failed
--   width, height  its size in screen pixels
--   pixels, bytes  the PNG's size
--   id             a video's id, the same at every size
--   ids            other images' ids, by size
--   sent           by size, when it was last shown; nil if the terminal doesn't have it
--   waiting        functions to call when it's made
--   fitted         whether it was made for the current size of the terminal's text
--   cells          if so, its size in cells, kept while it stands in for another
--   current        whether it has been shown itself, not just an older one in its place
--   failed         when its download failed
--   dropped        whether it should be downloaded again (M.retry)
local images = {}

-- latest: the last image shown, by what it shows (convert.lua). making: images being
-- made while an older one is shown. held: whether to wait before making more.
local latest, making, held = {}, {}, false

-- Goes up when new images may be ready to replace older ones. M.swapped is called then.
M.epoch = 0
function M.swapped() end
local count, clock, sent_bytes = 0, 0, 0

-- A PNG's width and height in pixels, and its density per inch (72 if it has none).
-- `ours` is whether convert.lua made it: it writes the density per inch, but labels it
-- per cm.
local function read_png(path, ours)
  local file = io.open(path, "rb")
  if not file then return nil end
  local data = file:read(4096)
  file:close()
  local function number(at)
    local a, b, c, d = data:byte(at, at + 3)
    return ((a * 256 + b) * 256 + c) * 256 + d
  end
  if not data or #data < 24 or data:sub(1, 8) ~= "\137PNG\r\n\26\n" then return nil end
  local density = 72
  local at = data:find("pHYs", 1, true)
  local pixels = data:find("IDAT", 1, true) or #data
  if at and at < pixels and at + 12 <= #data then
    local per_unit = number(at + 4)
    local metres = data:byte(at + 12) == 1
    if not ours then
      -- Without a unit, it's only the shape of the pixels.
      if metres and per_unit > 0 then density = per_unit * 0.0254 end
    elseif per_unit > 0 then
      density = metres and per_unit / 100 or per_unit
    end
  end
  return number(17), number(21), density
end

-- Sets the image's size on the screen from its pixels and density.
local function scale(image)
  local by = 96 / image.density * terminal.cell().scale
  image.width, image.height = image.pixels[1] * by, image.pixels[2] * by
end

local function measure(image)
  local width, height, density = read_png(image.file, vim.fs.dirname(image.file) == cache.DIR)
  if not width then
    image.state = "failed"
    return
  end
  image.state = "ready"
  image.pixels, image.density = { width, height }, density
  image.bytes = width * height * 4
  scale(image)
  if image.fitted then
    local cell = terminal.cell()
    image.cells = { math.max(1, math.floor(image.width / cell.width + 0.5)), math.max(1, math.floor(image.height / cell.height + 0.5)) }
  end
end

local function next_id()
  count = count + 1
  return BASE + count % 8192
end

-- Whether the image has to be made again: its file was deleted (cache.lua) and the
-- terminal doesn't have it.
function M.gone(image) return image.state == "ready" and not image.sent and not vim.uv.fs_stat(image.file) end

-- An older image of the same thing in another size, if it can still be shown.
local function stand_in(what, image)
  local other = what and latest[what]
  if other and other ~= image and other.state == "ready" and not M.gone(other) then return other end
end

local function made_one(image)
  if not making[image] then return end
  making[image] = nil
  if next(making) == nil then
    M.epoch = M.epoch + 1
    M.swapped()
  end
end

-- The image for a source (find.lua), in a window with `columns` for text and no larger
-- than `most`. If it isn't made yet, starts that and calls `made` when done. If an
-- older one can be shown meanwhile, returns that and true, and M.swapped is called
-- instead.
function M.get(source, columns, made, most)
  local file, key, make, what = convert.png(source, columns, most)
  local image = images[key]
  if image and M.gone(image) then image = nil end
  local other = not (image and image.current) and stand_in(what, image)
  if other and held then return other, true end
  if not image then
    image = { ids = {}, file = file, kind = source.kind, fitted = what ~= nil, state = "making", waiting = {} }
    if source.kind == "video" then image.id = next_id() end
    images[key] = image
    if make then
      make(function(ok, problem)
        if ok then
          measure(image)
        else
          image.state, image.problem = "failed", problem
          if source.kind == "picture" and source.path:find("^%w%w+://") then image.failed = vim.uv.now() end
        end
        local waiting = image.waiting
        image.waiting = {}
        for fn in pairs(waiting) do fn() end
        made_one(image)
      end)
    else
      measure(image)
    end
  end
  if other and image.state == "making" then making[image] = true end
  if other and next(making) then return other, true end
  if image.state == "making" then
    if made then image.waiting[made] = true end
    return image
  end
  image.current = true
  if what and image.state == "ready" then latest[what] = image end
  return image
end

-- Forgets pictures that failed to download at least `after` ms ago (by default RETRY), so that
-- they're tried again. Returns whether there were any.
M.RETRY = 60000
function M.retry(after)
  local any = false
  for key, image in pairs(images) do
    if image.failed and vim.uv.now() - image.failed >= (after or M.RETRY) then
      images[key], image.dropped, any = nil, true, true
    end
  end
  return any
end

-- Like M.get, but only if the image is already made, or an older one can stand in.
function M.made(source, columns)
  local _, key, make, what = convert.png(source, columns)
  if images[key] or not make then return M.get(source, columns) end
  local other = stand_in(what)
  if other then return other, true end
end

-- Turns waiting on or off. While on, images that have an older version aren't made,
-- since the text size is still changing.
function M.hold(on)
  held = on
  if not on then M.epoch = M.epoch + 1 end
end

-- The image's size in cells: its own size, or if that's too large, the largest that
-- keeps its shape. A small image inside a line of text is made one row tall. Inline
-- math is always one row. With `fill`, it's as large as fits, even if that's enlarged.
function M.size(image, max_width, max_height, inline, fill)
  local cell = terminal.cell()
  if image.kind == "inline" then
    local width = image.width / image.height * cell.height / cell.width
    return math.max(1, math.min(max_width, math.floor(width + 0.5))), 1
  end
  -- Subtract a little, so that rounding errors don't add a cell.
  local width = math.max(1, math.ceil(image.width / cell.width - 0.001))
  local height = math.max(1, math.ceil(image.height / cell.height - 0.001))
  if image.cells then width, height = image.cells[1], image.cells[2] end
  if fill then
    width, height = max_width, max_width * cell.width * image.height / image.width / cell.height
    if height > max_height then width, height = width * max_height / height, max_height end
    return math.max(1, math.floor(width + 0.5)), math.max(1, math.floor(height + 0.5))
  end
  if width > max_width or height > max_height then
    local shape = width / height
    local w, h = math.min(max_width, width), math.min(max_height, height)
    local fit_width, fit_height = math.floor(h * shape + 0.5), math.floor(w / shape + 0.5)
    if h ~= fit_height and w ~= fit_width then
      if shape > w / h then h = fit_height else w = fit_width end
    end
    width, height = math.max(1, w), math.max(1, h)
  end
  if inline and height <= 2 then width, height = math.ceil(width / height) + 2, 1 end
  return width, height
end

-- A size in cells as a single number.
local function size_number(width, height) return width * 512 + height end

local function drop(image, number)
  terminal.delete(image.id or image.ids[number])
  image.sent[number] = nil
  if next(image.sent) == nil then image.sent = nil end
  sent_bytes = sent_bytes - image.bytes
end

-- Deletes the images shown longest ago from the terminal, but not the one just sent.
local function make_room(for_image, for_number)
  while sent_bytes > M.LIMIT do
    local oldest, number, used
    for _, image in pairs(images) do
      for n, at in pairs(image.sent or {}) do
        if not (image == for_image and n == for_number) and (not used or at < used) then
          oldest, number, used = image, n, at
        end
      end
    end
    if not oldest then return end
    drop(oldest, number)
  end
end

-- Whether the terminal has the image in this size.
function M.sent(image, width, height)
  return image.sent ~= nil and image.sent[size_number(width, height)] ~= nil
end

local groups = {} -- by name

-- Makes the terminal show the image in this size (in cells). Returns the highlight
-- group for its placeholders, whose color is the image's id.
function M.show(image, width, height)
  clock = clock + 1
  cache.used(image.file)
  local number = size_number(width, height)
  image.ids[number] = image.id or image.ids[number] or next_id()
  local id = image.ids[number]
  if not M.sent(image, width, height) then
    if image.id and image.sent then
      -- A video has only one size at a time. Keep its frames.
      terminal.unplace(id)
      for other in pairs(image.sent) do image.sent[other] = nil end
    elseif image.sent and not vim.uv.fs_stat(image.file) then
      -- It's made again on the next draw (M.gone).
      for other in pairs(vim.deepcopy(image.sent)) do drop(image, other) end
    else
      terminal.send(id, image.file)
      image.sent = image.sent or {}
      sent_bytes = sent_bytes + image.bytes
    end
    if image.sent then
      terminal.place(id, 1, width, height)
      image.sent[number] = clock
      make_room(image, number)
    end
  else
    image.sent[number] = clock
  end
  local group = "NotedownImage_" .. id
  if not groups[group] then
    groups[group] = { fg = id, bg = "NONE", nocombine = true }
    vim.api.nvim_set_hl(0, group, groups[group])
  end
  return group
end

-- Marks every image as not sent, in case the terminal lost them.
function M.resend()
  for _, image in pairs(images) do image.sent = nil end
  sent_bytes = 0
end

-- Called when the window's size changes. Returns whether the size of a cell did too.
function M.resized()
  local before = terminal.cell()
  terminal.resized()
  if vim.deep_equal(terminal.cell(), before) then return false end
  M.epoch = M.epoch + 1
  for _, image in pairs(images) do
    if image.state == "ready" then scale(image) end
  end
  return true
end

-- Sets our highlight groups again, since a new colorscheme clears them.
function M.recolor()
  for name, colors in pairs(groups) do vim.api.nvim_set_hl(0, name, colors) end
end

function M.clear()
  for _, image in pairs(images) do
    for number in pairs(vim.deepcopy(image.sent or {})) do drop(image, number) end
  end
end

return M
