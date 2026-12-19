#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
swift run Skywave --screenshots
swift Scripts/social.swift
ffmpeg -loglevel error -y -i docs/stations.png -i docs/kept.png -i docs/moments.png \
  -filter_complex '[0:v]format=rgba[a];[1:v]format=rgba[b];[2:v]format=rgba[c];[c]pad=iw:1252:0:0:color=black@0[c2];[a][b][c2]concat=n=3:v=1:a=0,settb=1/100,setpts=if(eq(N\,0)\,0\,if(eq(N\,1)\,300\,450)),split[x][y];[x]palettegen[p];[y][p]paletteuse' \
  -fps_mode vfr -final_delay 300 docs/skywave.gif
