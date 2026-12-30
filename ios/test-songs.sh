#!/bin/bash
# Six more made-up songs with covers and genres, so the Replay test has something to rank
set -euo pipefail
cd /tmp/songs
song() { # number, title, artist, album, genre, note, colours
  ffmpeg -v error -y -f lavfi -i "gradients=size=600x600:c0=$7:c1=$8:x0=0:y0=0:x1=600:y1=600" -frames:v 1 /tmp/c.png
  ffmpeg -v error -y -f lavfi -i "sine=$6:duration=50" -i /tmp/c.png -map 0:a -map 1:v -c:a alac -c:v png -disposition:v attached_pic -metadata title="$2" -metadata artist="$3" -metadata album="$4" -metadata genre="$5" "$1.m4a"; }
song "11 paper" "Paper Boats" "Sample & Hold" "Placeholder Nights" "Electronic" 262 0x2b1055 0xf2784b
song "12 signal" "Signal Lost" "Test Pattern" "Color Bars" "Rock" 294 0x0f3d3e 0x7bd389
song "13 lorem" "Lorem" "The Placeholders" "Ipsum" "Pop" 330 0x6a0f3c 0xffb3c1
song "14 dolor" "Dolor Sit" "The Placeholders" "Ipsum" "Pop" 349 0x12355b 0x6fd3ff
song "15 draft" "Second Draft" "Sample & Hold" "Placeholder Nights" "Electronic" 392 0x3a1c00 0xffc15e
song "16 stand" "Please Stand By" "Test Pattern & The Placeholders" "Color Bars" "Rock" 440 0x222222 0xdddddd
