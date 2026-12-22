-- Playing videos. A video's image starts as its first frame (convert.lua). To
-- play it, ffmpeg writes the frames as fast as they're shown, each to a file
-- that the terminal deletes once it has read it. The terminal keeps two: the
-- one shown and a hidden one, which the next is put in before they swap. So a
-- video can be any length, never flickers, and nvim handles no pixels: its text
-- and marks don't change.
--
-- The same ffmpeg plays the sound, so that the two keep time. A video that waits
-- has no ffmpeg: a new one goes on from where it was.
--
-- A video plays while it's on the screen, and waits while it isn't. An image
-- shown in several places is one video.

local terminal = require("notedown.images.terminal")

local M = {}

-- Frames shown a second, whatever the video has.
M.FPS = 30
-- How often to look for a frame that's due, and to check that a video is still
-- on the screen and its file the same (ms).
local TICK, CHECK = 8, 500
-- ffmpeg is ended if this many frames wait to be shown, as nvim is busy, and
-- started again when it isn't.
local MOST_WAITING = 45

-- By image (store.lua): { path, loop, sound, playing, at, shown, started,
-- frames, front, sent, dir, pid, length, delay, watch }. playing is whether it
-- should be, on the screen or not; at, the seconds into the video that ffmpeg
-- began; shown, the number of the frame that is, from there; started, when the
-- first was due; frames, how many the terminal has, of the image sent as sent
-- (its table in store.lua), and front, the one shown; dir, where ffmpeg puts
-- frames, while there is one; length, the video's, and delay, how late the sound
-- is heard, in seconds; watch, by buffer, { visible(), changed() } from
-- images/init.lua.
local players = {}
local timer

-- Play $file from $at seconds: $fps frames a second, of $width by $height, to
-- files in $dir, and with $sound, its sound to the speakers. Tells nvim the
-- process id of the ffmpeg that does, the video's length and the sound's delay.
-- It never outlives nvim, and is ended (leaving $dir/cut) when over $most frames
-- wait.
--
-- That ffmpeg only keeps time. Two others decode the picture and the sound for
-- it, new ones each time through a video that repeats. Each time is a number of
-- whole frames, and as much sound, cut or filled with silence: so they stay
-- together. (ffmpeg's own -stream_loop gets the length wrong after -ss.) Where
-- there's nothing to play sound on, it's dropped. Bluetooth headphones are heard
-- late, and PipeWire knows by how much.
local PLAY = [[
trap '' HUP # (the terminal closing: there's still $dir to delete)
dir=$1 nvim=$2 most=$3 file=$4 at=$5 loop=$6 sound=$7 fps=$8 width=$9
shift 9; height=$1
about=$(ffprobe -v error -show_entries stream=codec_type,duration:format=duration -of csv=p=0 "$file")
length=$(echo "$about" | sed -n 's/^video,\([0-9.]*\)$/\1/p; s/^\([0-9.]*\)$/\1/p' | grep -m1 .)
[ -n "$length" ] && echo "$about" | grep -q '^audio' || sound=0
delay=0
if [ $sound = 1 ]; then
  sink=$(wpctl inspect @DEFAULT_AUDIO_SINK@ | sed -n '1s/^id \([0-9]*\).*/\1/p')
  [ -n "$sink" ] && delay=$(pw-cli enum-params "$sink" Latency |
    awk '/maxNs/ { getline; if ($2 > most) most = $2 } END { printf "%.3f", most / 1e9 }')
fi
if [ "$(uname)" = Darwin ]; then speakers=audiotoolbox; else speakers=pulse; fi
[ -d "$dir" ] || exit

# Once through, from $2 seconds, of the picture or the sound ($1).
once() {
  frames=
  if [ $loop = 1 ] && [ -n "$length" ]; then
    frames=$(awk "BEGIN { printf \"%d\", ($length - $2) * $fps + 0.5 }")
    [ "$frames" -gt 0 ] || [ "$2" != 0 ] || frames=1
    [ "$frames" -gt 0 ] || return 0
  fi
  if [ $1 = picture ]; then
    ffmpeg -v error -ss "$2" -i "$file" -map 0:v:0 \
      -vf "fps=$fps,scale=$width:$height${frames:+,tpad=stop=-1:stop_mode=clone}" ${frames:+-frames:v $frames} \
      -f rawvideo -pix_fmt rgb24 - </dev/null
  else
    ffmpeg -v error -ss "$2" -i "$file" -map 0:a:0 \
      -af "aresample=48000:async=1:first_pts=0${frames:+,apad,atrim=end_sample=$((frames * 48000 / fps))}" \
      -ac 2 -f s16le - </dev/null
  fi
}
every() {
  once $1 "$at" && [ $loop = 1 ] && while once $1 0; do :; done
}

set -- ffmpeg -v error -re -f rawvideo -pix_fmt rgb24 -video_size "${width}x$height" -framerate "$fps" -i pipe:0
[ $sound = 0 ] || set -- "$@" -re -f s16le -ar 48000 -ac 2 -i pipe:3
set -- "$@" -map 0:v -f image2 -atomic_writing 1 -c:v rawvideo "$dir/tty-graphics-protocol-%d.rgb"
[ $sound = 0 ] || set -- "$@" -map 1:a -c:a pcm_s16le -f tee "[f=null]-|[f=$speakers:onfail=ignore]notedown"

( { [ $sound = 0 ] || every sound; } | {
    exec 3<&0
    every picture 3<&- |
      sh -c 'echo $$ > "$0/pid"; echo "$$ $1 $2"; shift 2; exec "$@"' "$dir" "${length:-0}" "$delay" "$@"
  }
  : > "$dir/end" ) &
playing=$!
while [ -d "$dir" ] && [ ! -e "$dir/end" ]; do
  sleep 1
  if ! kill -0 "$nvim"; then
    kill -9 "$(cat "$dir/pid")"
  else
    set -- "$dir"/*
    [ $# -le "$most" ] || { : > "$dir/cut"; kill -9 "$(cat "$dir/pid")"; }
  fi
done
wait $playing
kill -0 "$nvim" || rm -rf "$dir"
]]

local function frame(player, number)
  -- (the terminal deletes only files with this in their name)
  return ("%s/tty-graphics-protocol-%d.rgb"):format(player.dir, number)
end

local function kill(pid) pcall(vim.uv.kill, pid, "sigkill") end

-- End the player's ffmpeg, for start to go on from the frame shown.
local function halt(player)
  if not player.dir then return end
  if player.pid then kill(player.pid) end
  -- (moved first, so that nothing is put in it meanwhile)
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
  local command = { "sh", "-c", PLAY, "sh", dir, vim.fn.getpid(), MOST_WAITING, player.path, ("%.3f"):format(player.at),
    player.loop and 1 or 0, player.sound and 1 or 0, M.FPS, image.pixels[1], image.pixels[2] }
  player.dir, player.length, player.delay = dir, 0, 0
  local ok = pcall(vim.system, vim.tbl_map(tostring, command), {
    stderr = false,
    stdout = function(_, data)
      local pid, length, delay = (data or ""):match("(%d+) (%S+) (%S+)")
      if not pid then return end
      if player.dir ~= dir then
        kill(tonumber(pid)) -- (paused before it had begun)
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

-- Show the frame that's due, or the last that ffmpeg has made, passing over
-- earlier ones: the sound doesn't wait.
local function advance(image, player, now)
  if not image.sent then return end -- (sent again on the next draw)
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

-- Whether videos can play: not over ssh, where the terminal can't read the
-- frames' files, or without ffmpeg.
function M.can_play()
  return not terminal.remote() and vim.fn.executable("ffmpeg") == 1
end

-- The buffer's videos, each { image, source, visible, changed, check_file }:
-- whether it's on the screen, what to call when it starts or stops, and to look
-- at its file again. Those on the screen play if they should, and those no longer
-- in the buffer are forgotten.
function M.sync(buf, list)
  local present = {}
  for _, video in ipairs(list) do
    local image, source = video.image, video.source
    local player = players[image]
    if not player then
      player = { path = source.path, playing = source.auto and M.can_play(), at = 0, shown = 0, watch = {} }
      players[image] = player
      -- (it was drawn as paused)
      if player.playing then video.changed() end
    end
    if player.loop ~= source.loop or player.sound ~= source.sound then
      halt(player) -- (ffmpeg is told at the start)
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

-- Whether the video plays, for its caption.
function M.playing(image)
  return players[image] ~= nil and players[image].playing == true
end

-- Play or pause; from the beginning, once it has ended.
function M.toggle(image)
  local player = players[image]
  if not player then return end
  if not M.can_play() then
    vim.notify("notedown: playing videos needs ffmpeg, and doesn't work over ssh", vim.log.levels.WARN)
    return
  end
  player.playing = not player.playing
  if player.playing then go(image, player) else halt(player) end
  changed(player)
end

-- Every video waits (nvim is suspended), or is forgotten (it's closing).
function M.wait_all()
  for _, player in pairs(players) do halt(player) end
end

function M.stop_all()
  for _, player in pairs(players) do halt(player) end
  players = {}
end

return M
