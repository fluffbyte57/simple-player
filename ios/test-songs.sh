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
# Made-up words with a long break in the middle
printf '[00:01.00]Paper boats are floating down the river\n[00:04.00]Folded out of yesterday\n[00:07.00]Every little corner holds a wonder, and the water carries it away\n[00:12.00]Oh-oh-oh, slowly, oh-oh\n[00:24.00]Back again when morning comes around\n[00:28.00]Paper boats are never really lost\n' > "11 paper.lrc"
# A drum twice a second, for the cat
ffmpeg -v error -y -f lavfi -i "gradients=size=600x600:c0=0x0b3954:c1=0xff6663:x0=0:y0=0:x1=600:y1=600" -frames:v 1 /tmp/c.png
ffmpeg -v error -y -f lavfi -i "aevalsrc='0.8*sin(2*PI*60*t)*exp(-14*mod(t,0.5))+0.05*sin(2*PI*523*t)':s=44100:d=40" -i /tmp/c.png -map 0:a -map 1:v -c:a alac -c:v png -disposition:v attached_pic -metadata title="Nine Lives" -metadata artist="The Placeholders" -metadata album="Ipsum" -metadata genre="Pop" "17 kick.m4a"
# Two made-up songs with a swear in them, for the E and the bleep
printf '[00:01.00]Somebody lost the signal again\n[00:04.00]This damn antenna is full of shit today\n[00:09.00]And nobody knows what to do\n[00:14.00]Turn it off, turn it on\n' > "12 signal.lrc"
printf '[00:01.00]well shit\n[00:03.00]that is all\n' > "05 aac.lrc"
# The same made-up song twice: the second one begins 1.48 seconds later and sounds a little different, like an Atmos version
ffmpeg -v error -y -f lavfi -i "aevalsrc='0.7*(random(0)*2-1)*exp(-16*mod(t,0.25))*gt(mod(abs(sin(floor(t/0.25)*12.9898))*43758.5,1),0.5)+0.4*sin(2*PI*70*t)*exp(-9*mod(t,0.5))*gt(mod(abs(sin(floor(t/0.5)*78.233))*9631.7,1),0.4)':s=44100:d=70" -c:a alac -metadata title="Echo" -metadata artist="Twin Test" -metadata album="Two of Them" "18 echo.m4a"
ffmpeg -v error -y -i "18 echo.m4a" -af "adelay=1480:all=1,lowpass=f=6000,volume=0.7" -c:a alac -metadata title="Echo" -metadata artist="Twin Test" -metadata album="Two of Them" "19 echo.m4a"
printf '[00:01.00]Say it once\n[00:05.00]Say it twice\n' | tee "18 echo.lrc" > "19 echo.lrc"
