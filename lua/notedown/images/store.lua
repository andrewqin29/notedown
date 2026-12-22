-- The images of this session: each one's PNG (convert.lua), its size, and
-- whether the terminal has it. An image shown in several places is one image,
-- sent once for each size it's shown at: a placement's number would tell the sizes
-- apart, but nvim only gives the terminal the color that holds it (that of an
-- underline) for text that's underlined.
--
-- When the terminal's text changes size (its zoom), all need making again. Until they're
-- all made the ones before show, stretched by the terminal, and then the new ones at once
-- (M.swapped); and none are made for the sizes gone through on the way (M.hold).

local cache = require("notedown.images.cache")
local convert = require("notedown.images.convert")
local terminal = require("notedown.images.terminal")

local M = {}

-- The most image data, in bytes as the terminal keeps it (4 a pixel), sent
-- before the images not shown for longest are dropped from it. (Ghostty
-- keeps 320 MB.)
M.LIMIT = 200 * 1024 * 1024

-- Image numbers are 24 bits, as a color holds them: this nvim's 10, as others
-- may be running in the same terminal, then the image's. (From 8192, as
-- snacks.nvim numbers its own the same way from 30.)
local pid = vim.fn.getpid()
local BASE = bit.lshift(bit.band(bit.bxor(pid, bit.rshift(pid, 5), bit.rshift(pid, 10)), 0x3ff), 14) + 8192

-- By key (convert.lua): { id, ids, file, kind, state, width, height, pixels, bytes, sent,
-- waiting, problem, failed, dropped }. id is a video's number, the same at any size, for its frames to go
-- to; ids, others' by size. state is "making", "ready" or "failed", with why in problem; width and height are in
-- the screen's pixels, and pixels its own; sent, once the terminal has it, when each size
-- it has was last shown; waiting, what to call once it's made; fitted, whether it was made for the
-- size of the terminal's text, and then cells, its size in those: it keeps it standing in
-- for one of another size, so the lines below stay where they are; current, once it has been
-- shown rather than one standing in for it; failed, when a download did, and dropped, whether
-- it's to be tried again since (M.retry).
local images = {}

-- By what they're of (convert.lua): the image last shown. And the ones being made while
-- another stands in for them, and whether more are to wait.
local latest, making, held = {}, {}, false

-- Goes up when images that were stood in for may be there; what to call then.
M.epoch = 0
function M.swapped() end
local count, clock, sent_bytes = 0, 0, 0

-- A PNG's width and height in pixels, and its density as a number per
-- centimetre: 72 for one without.
local function read_png(path)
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
    if per_unit > 0 then density = metres and per_unit / 100 or per_unit end
  end
  return number(17), number(21), density
end

-- Its size on the screen, by its own and its density: taken as per inch, whatever it's
-- called, as that is what the images made here mean by it.
local function scale(image)
  local by = 96 / image.density * terminal.cell().scale
  image.width, image.height = image.pixels[1] * by, image.pixels[2] * by
end

local function measure(image)
  local width, height, density = read_png(image.file)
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

-- Whether the image's file was deleted (cache.lua) and the terminal doesn't have it
-- either: it has to be made again.
function M.gone(image) return image.state == "ready" and not image.sent and not vim.uv.fs_stat(image.file) end

-- The image of another size there is of what's the same, if the terminal has it or can.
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

-- The image for what find.lua found, in a window with that many columns for
-- text, no larger than most. If it's still to be made, that starts, and made is called
-- after; or if another stands in for it, that one and true, and M.swapped is.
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

-- Forget the pictures that couldn't be downloaded, RETRY ms or longer ago, so they're tried
-- again when next asked for. Whether there were any.
M.RETRY = 60000
function M.retry()
  local any = false
  for key, image in pairs(images) do
    if image.failed and vim.uv.now() - image.failed >= M.RETRY then
      images[key], image.dropped, any = nil, true, true
    end
  end
  return any
end

-- The same, only if it's been made before, or another can stand in for it.
function M.made(source, columns)
  local _, key, make, what = convert.png(source, columns)
  if images[key] or not make then return M.get(source, columns) end
  local other = stand_in(what)
  if other then return other, true end
end

-- Whether images that others can stand in for are to wait before they're made: the size of
-- the text is changing.
function M.hold(on)
  held = on
  if not on then M.epoch = M.epoch + 1 end
end

-- The image's size in cells: its own if that's within max_width by
-- max_height, else the largest of its shape that is. In a line of text (inline)
-- a small one is made one row tall. Inline math is made for one row, and as wide
-- as that makes it.
function M.size(image, max_width, max_height, inline)
  local cell = terminal.cell()
  if image.kind == "inline" then
    local width = image.width / image.height * cell.height / cell.width
    return math.max(1, math.min(max_width, math.floor(width + 0.5))), 1
  end
  -- (a hair less, so a whole number of cells isn't rounded up to one more)
  local width = math.max(1, math.ceil(image.width / cell.width - 0.001))
  local height = math.max(1, math.ceil(image.height / cell.height - 0.001))
  if image.cells then width, height = image.cells[1], image.cells[2] end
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

-- A size, in cells, as one number.
local function size_number(width, height) return width * 512 + height end

local function drop(image, number)
  terminal.delete(image.id or image.ids[number])
  image.sent[number] = nil
  if next(image.sent) == nil then image.sent = nil end
  sent_bytes = sent_bytes - image.bytes
end

-- Those shown longest ago go, but not the one just sent.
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

-- Whether the terminal has the image at that size.
function M.sent(image, width, height)
  return image.sent ~= nil and image.sent[size_number(width, height)] ~= nil
end

local groups = {} -- highlight groups by name

-- Have the terminal show the image at that size, in cells. The highlight
-- group its placeholders need, whose color says which image they are.
function M.show(image, width, height)
  clock = clock + 1
  cache.used(image.file)
  local number = size_number(width, height)
  image.ids[number] = image.id or image.ids[number] or next_id()
  local id = image.ids[number]
  if not M.sent(image, width, height) then
    if image.id and image.sent then
      -- (a video is at one size, the last: its frames stay)
      terminal.unplace(id)
      for other in pairs(image.sent) do image.sent[other] = nil end
    elseif image.sent and not vim.uv.fs_stat(image.file) then
      -- (made again on the next draw: M.gone)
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

-- The terminal may have lost its images: each is sent again when next shown.
function M.resend()
  for _, image in pairs(images) do image.sent = nil end
  sent_bytes = 0
end

-- The window's cells may have changed size: whether they did.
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

-- A new colorscheme clears highlight groups.
function M.recolor()
  for name, colors in pairs(groups) do vim.api.nvim_set_hl(0, name, colors) end
end

function M.clear()
  for _, image in pairs(images) do
    for number in pairs(vim.deepcopy(image.sent or {})) do drop(image, number) end
  end
end

return M
