#!/bin/bash
# Songs with real photos as covers, from the pictures every Mac comes with, to see if the depth looks right
set -euo pipefail
cd /tmp/songs; n=0
ls -d /Library/User\ Pictures/* /System/Library/Desktop\ Pictures/* 2>/dev/null | head -60
pick() { find "/Library/User Pictures" "/System/Library/Desktop Pictures" -type f \( -name '*.heic' -o -name '*.jpg' -o -name '*.tif' -o -name '*.png' \) 2>/dev/null | grep -iE "$1" | head -1 || true; }
for w in 'eagle|owl|parrot' 'penguin|lion|zebra|panda' 'dahlia|poppy|lotus|rose|sunflower' 'guitar|drum|piano|turntable|medal|baseball|ball' 'sierra|yosemite|big sur|catalina|cliff|lake|mojave|tahoe'; do
  P=$(pick "$w"); [ -n "$P" ] || { echo "nothing for $w"; continue; }; echo "$P"
  sips -s format png -Z 1400 "$P" --out /tmp/d.png > /dev/null
  T=""; [ $n -ne 1 ] || T=",drawtext=text='DEEP':fontsize=190:fontcolor=white:x=(w-tw)/2:y=90"
  ffmpeg -v error -y -i /tmp/d.png -vf "crop='min(iw,ih)':'min(iw,ih)',scale=1000:1000$T" -frames:v 1 /tmp/c.png || ffmpeg -v error -y -i /tmp/d.png -vf "crop='min(iw,ih)':'min(iw,ih)',scale=1000:1000" -frames:v 1 /tmp/c.png
  ffmpeg -v error -y -f lavfi -i "sine=300:duration=30" -i /tmp/c.png -map 0:a -map 1:v -c:a alac -c:v png -disposition:v attached_pic -metadata title="Deep $n" -metadata artist="Deep Test" -metadata album="Deep $n" "3$n deep.m4a"; n=$((n + 1))
done
echo "deep: $n covers"; [ $n -gt 0 ]
