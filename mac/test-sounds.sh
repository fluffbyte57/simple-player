#!/bin/bash
# Makes short test songs in /tmp/songs: plain tones with made-up names and a made-up cover
set -euo pipefail
command -v ffmpeg || brew install --quiet ffmpeg
mkdir -p /tmp/songs && cd /tmp/songs
tone() { ffmpeg -v error -y -f lavfi -i "sine=440:duration=8:sample_rate=$1" -ac "$2" -metadata title="$3" -metadata artist="Test" -metadata album="Tones" "${@:5}" "$4"; }
ffmpeg -v error -y -f lavfi -i "mandelbrot=size=600x600" -frames:v 1 /tmp/cover.png      # a made-up cover
tone 44100 2 "ALAC tone" "01 alac.m4a" -c:a alac
tone 96000 2 "Hi-res tone" "02 hires.m4a" -c:a alac -sample_fmt s32p
tone 44100 2 "FLAC tone" "03 flac.flac"
tone 44100 2 "MP3 tone" "04 mp3.mp3" -b:a 192k
tone 44100 2 "AAC tone" "05 aac.m4a" -c:a aac -b:a 192k
tone 48000 6 "Surround tone" "06 surround.m4a" -c:a eac3 -b:a 448k -f mp4
tone 48000 6 "Raw surround" "07 raw.ec3" -c:a eac3 -b:a 448k -f eac3
tone 48000 2 "WAV 100% #1" "08 wav 100% #1.wav" -c:a pcm_s24le
for f in "01 alac.m4a" "03 flac.flac"; do
  ffmpeg -v error -y -i "$f" -i /tmp/cover.png -map 0:a -map 1:v -c:a copy -c:v png -disposition:v attached_pic "/tmp/with.${f##*.}" && mv "/tmp/with.${f##*.}" "$f"; done
printf 'not music at all' > "09 broken.m4a"
printf '[ti:x]\n[00:01.00]first line\n[00:03.00]second line\n[00:05.00]third line\n' > "01 alac.lrc"
ls -la
