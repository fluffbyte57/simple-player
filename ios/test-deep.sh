#!/bin/bash
# Songs with real photos as covers, to see if the depth looks right: a landscape every Mac comes with, and free pictures
# from scikit-image (a cat and a cup, both CC0, and a rocket, public domain) and from the Kodak test set, which may be used
# freely (sea, a stream with trees, a lagoon, a lake, a beach). They're only used on the test Mac.
set -euo pipefail
cd /tmp/songs; n=0; mkdir -p /tmp/deep
for f in chelsea.png coffee.png rocket.jpg; do curl -sSfL --retry 4 -o "/tmp/deep/$f" "https://raw.githubusercontent.com/scikit-image/scikit-image/v0.24.0/skimage/data/$f"; done
find "/System/Library/Desktop Pictures" -type f -size +200k 2>/dev/null | head -40 || true
N=0; while read -r P; do sips -s format png -Z 1400 "$P" --out /tmp/deep/land$N.png > /dev/null && N=$((N + 1)); done < <(find "/System/Library/Desktop Pictures" -type f -size +200k \( -name '*.heic' -o -name '*.jpg' \) 2>/dev/null | grep -iE 'sierra|yosemite|big sur|catalina|cliff|lake|mojave|tahoe|tree|valley|river|redwood|vineyard|meadow|coast' | head -4)
for k in 06 10 12 13 16; do curl -sSfL --retry 4 -o /tmp/deep/water$k.png "https://r0k.us/graphics/kodak/kodak/kodim$k.png" || echo "no kodim$k"; done
# A flat, drawn cover with big letters: nothing in it should tear
ffmpeg -v error -y -f lavfi -i "color=0xf2c14e:size=1000x1000" -vf "drawbox=x=120:y=560:w=760:h=300:color=0x2b2d42:t=fill,drawbox=x=300:y=200:w=400:h=400:color=0xd90429:t=fill" -frames:v 1 /tmp/deep/poster.png
for f in chelsea.png coffee.png rocket.jpg land0.png land1.png land2.png land3.png poster.png water06.png water13.png water16.png water10.png water12.png; do
  [ -f "/tmp/deep/$f" ] || continue
  ffmpeg -v error -y -i "/tmp/deep/$f" -vf "crop='min(iw,ih)':'min(iw,ih)',scale=1000:1000:flags=lanczos" -frames:v 1 /tmp/c.png
  ffmpeg -v error -y -f lavfi -i "sine=300:duration=30" -i /tmp/c.png -map 0:a -map 1:v -c:a alac -c:v png -disposition:v attached_pic -metadata title="Deep $n ${f%.*}" -metadata artist="Deep Test" -metadata album="Deep $n" "3$n deep.m4a"; n=$((n + 1))
done
echo "deep: $n covers"; [ $n -ge 4 ]
