-- Plays videos. A video starts as an image of its first frame (convert.lua). To play
-- it, ffmpeg writes each frame to a file when it's due, and the terminal reads and
-- deletes it. The terminal has two frames, one shown and one hidden. We put the next
-- frame in the hidden one and then swap them, so videos don't flicker and can be any
-- length. The note's text and marks don't change.
--
-- The same ffmpeg plays the sound, which keeps the two in sync. Pausing ends ffmpeg,
-- and a new one continues from the same time.
--
-- Videos only play while they're on the screen. A video shown in several places is
-- played once.

local terminal = require("notedown.images.terminal")

local M = {}

-- Frames per second, for every video.
M.FPS = 30
-- How often to check for a new frame, and how often to check that a video is still on
-- the screen and its file hasn't changed (ms).
local TICK, CHECK = 8, 500
-- If Neovim is busy and this many frames are waiting, ffmpeg is ended. It's started
-- again when Neovim is ready.
local MOST_WAITING = 45

-- State by image (store.lua):
--
--   path, loop, sound
--   playing        whether it should play, even if it's off the screen
--   at             where in the video ffmpeg started (seconds)
--   shown          the number of the current frame, counted from there
--   started        when the first frame was due
--   frames, front  how many frames the terminal has, and which one is shown
--   sent           the image's `sent` (store.lua) that those belong to
--   dir, pid       ffmpeg's folder for frames, and its process, while it runs
--   length, delay  the video's length, and how late its sound is heard (seconds)
--   watch          by buffer: { visible(), changed(), check_file() } from init.lua
local players = {}
local timer

-- The script that plays a video with ffmpeg.
local PLAY = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/play.sh"

local function frame(player, number)
  -- The terminal only deletes files with this in their name.
  return ("%s/tty-graphics-protocol-%d.rgb"):format(player.dir, number)
end

local function kill(pid) pcall(vim.uv.kill, pid, "sigkill") end

-- Ends ffmpeg, and remembers the time so that start() can continue from there.
local function halt(player)
  if not player.dir then return end
  if player.pid then kill(player.pid) end
  -- Rename it first, so that nothing is added while we delete it.
  local gone = player.dir .. ".gone"
  vim.uv.fs_rename(player.dir, gone)
  vim.fn.delete(gone, "rf")
  player.at = player.at + player.shown / M.FPS
  if player.loop and player.length > 0 then player.at = player.at % player.length end
  player.dir, player.pid, player.shown, player.started = nil, nil, 0, nil
end

local function start(image, player)
  local parent = vim.fn.isdirectory("/dev/shm") == 1 and "/dev/shm" or vim.uv.os_tmpdir()
  local dir = vim.uv.fs_mkdtemp(parent .. "/notedown-XXXXXX")
  if not dir then return false end
  local command = { "sh", PLAY, dir, vim.fn.getpid(), MOST_WAITING, player.path, ("%.3f"):format(player.at),
    player.loop and 1 or 0, player.sound and 1 or 0, M.FPS, image.pixels[1], image.pixels[2] }
  player.dir, player.length, player.delay = dir, 0, 0
  local ok = pcall(vim.system, vim.tbl_map(tostring, command), {
    stderr = false,
    stdout = function(_, data)
      local pid, length, delay = (data or ""):match("(%d+) (%S+) (%S+)")
      if not pid then return end
      if player.dir ~= dir then
        kill(tonumber(pid)) -- paused before ffmpeg had started
      else
        player.pid, player.length, player.delay = tonumber(pid), tonumber(length) or 0, tonumber(delay) or 0
      end
    end,
  })
  if not ok then halt(player) end
  return ok
end

local function visible(player)
  for _, watch in pairs(player.watch) do
    if watch.visible() then return true end
  end
  return false
end

local function changed(player)
  for _, watch in pairs(player.watch) do watch.changed() end
end

-- Shows the frame that's due, or the latest one ffmpeg has written. Skips older ones,
-- since the sound doesn't wait.
local function advance(image, player, now)
  if not image.sent then return end -- the image is sent again on the next draw
  local due = player.started and math.floor((now - player.started) / 1e9 * M.FPS) + 1 or 1
  if due <= player.shown then return end
  due = math.min(due, player.shown + 2 * MOST_WAITING)
  while due > player.shown + 1 and not vim.uv.fs_stat(frame(player, due)) do due = due - 1 end
  local file = frame(player, due)
  if not vim.uv.fs_stat(file) then
    if vim.uv.fs_stat(player.dir .. "/cut") then
      halt(player)
      if not start(image, player) then player.playing = false end
    elseif vim.uv.fs_stat(player.dir .. "/end") then
      halt(player)
      player.playing, player.at = false, 0
      changed(player)
    end
    return
  end
  for number = player.shown + 1, due - 1 do vim.uv.fs_unlink(frame(player, number)) end
  if player.sent ~= image.sent then player.sent, player.frames, player.front = image.sent, 1, 1 end
  local back = player.front == 1 and 2 or 1
  terminal.frame(image.id, file, image.pixels[1], image.pixels[2], back <= player.frames and back or nil)
  terminal.show_frame(image.id, back)
  player.frames, player.front = 2, back
  player.started = player.started or now + player.delay * 1e9
  player.shown = due
end

local checked = 0

local function tick()
  local now, running = vim.uv.hrtime(), false
  local check = now - checked > CHECK * 1e6
  if check then checked = now end
  for image, player in pairs(players) do
    if player.playing and player.dir then
      if check and not visible(player) then
        halt(player)
      else
        if check then
          for _, watch in pairs(player.watch) do watch.check_file() end
        end
        advance(image, player, now)
      end
      running = running or player.playing and player.dir ~= nil
    end
  end
  if not running then timer:stop() end
end

local function go(image, player)
  if not player.dir and not start(image, player) then
    player.playing = false
    return
  end
  timer = timer or assert(vim.uv.new_timer())
  if not timer:is_active() then timer:start(0, TICK, vim.schedule_wrap(tick)) end
end

-- Whether videos can play. They need ffmpeg, and don't work over ssh, because the
-- terminal can't read the frames' files.
function M.can_play()
  return not terminal.remote() and vim.fn.executable("ffmpeg") == 1
end

-- Sets the buffer's videos: { image, source, visible, changed, check_file }. The
-- functions tell whether it's on the screen, are called when it starts or stops, and
-- check its file. Plays the visible ones that should play, and forgets those no longer
-- in the buffer.
function M.sync(buf, list)
  local present = {}
  for _, video in ipairs(list) do
    local image, source = video.image, video.source
    local player = players[image]
    if not player then
      player = { path = source.path, playing = source.auto and M.can_play(), at = 0, shown = 0, watch = {} }
      players[image] = player
      -- It was drawn as paused.
      if player.playing then video.changed() end
    end
    if player.loop ~= source.loop or player.sound ~= source.sound then
      halt(player) -- ffmpeg gets these when it starts
      player.loop, player.sound = source.loop, source.sound
    end
    local others = present[image]
    present[image] = {
      visible = function() return video.visible() or others ~= nil and others.visible() end,
      changed = video.changed,
      check_file = video.check_file,
    }
  end
  for image, player in pairs(players) do
    player.watch[buf] = present[image]
    if next(player.watch) == nil then
      halt(player)
      players[image] = nil
    elseif player.playing then
      if visible(player) then go(image, player) else halt(player) end
    end
  end
end

-- Whether the video is playing, for its caption.
function M.playing(image)
  return players[image] ~= nil and players[image].playing == true
end

-- Plays or pauses a video. One that has ended starts over.
function M.toggle(image)
  local player = players[image]
  if not player then return end
  if not M.can_play() then
    require("notedown.util").warn("playing videos needs ffmpeg, and doesn't work over ssh")
    return
  end
  player.playing = not player.playing
  if player.playing then go(image, player) else halt(player) end
  changed(player)
end

-- Pauses every video (when Neovim is suspended), or forgets them all (when it closes).
function M.wait_all()
  for _, player in pairs(players) do halt(player) end
end

function M.stop_all()
  for _, player in pairs(players) do halt(player) end
  players = {}
end

return M
