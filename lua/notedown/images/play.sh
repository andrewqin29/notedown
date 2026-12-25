#!/bin/sh
# Plays $file from $at seconds: writes frames of $width by $height to $dir, $fps per
# second, and plays the sound if $sound is 1. Prints ffmpeg's process id, the video's
# length and the sound's delay. Ends when Neovim does, or if over $most frames are
# waiting (it then creates $dir/cut).
#
# That ffmpeg only does the timing. Two others decode the picture and the sound for it,
# and are started again each time the video repeats. Each round is a whole number of
# frames with exactly as much sound, cut or filled with silence, so they stay in sync.
# (ffmpeg's own -stream_loop gets the length wrong after -ss.) If there's nothing to
# play sound on, it's skipped. Bluetooth headphones play late, and PipeWire tells us by
# how much.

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
