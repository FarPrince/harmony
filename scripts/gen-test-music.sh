#!/usr/bin/env bash
# Generates a small tagged sample library (sine tones + generated cover art) in ./test-music
set -euo pipefail
OUT="${1:-$(dirname "$0")/../test-music}"
mkdir -p "$OUT"
gen() { # artist album year genre n title freq color
  local dir="$OUT/$1/$2"; mkdir -p "$dir"
  local cover="$dir/.cover.png"
  [ -f "$cover" ] || ffmpeg -v error -y -f lavfi -i "color=c=$8:s=500x500" -frames:v 1 "$cover"
  local f="$dir/$(printf '%02d' "$5") - $6.mp3"
  ffmpeg -v error -y -f lavfi -i "sine=frequency=$7:duration=24" -i "$cover" -map 0:a -map 1:v -c:a libmp3lame -b:a 128k -c:v mjpeg \
    -id3v2_version 3 -metadata:s:v title="Album cover" -metadata:s:v comment="Cover (front)" -disposition:v attached_pic \
    -metadata title="$6" -metadata artist="$1" -metadata album="$2" -metadata album_artist="$1" \
    -metadata date="$3" -metadata genre="$4" -metadata track="$5/4" "$f"
}
names=("Dawn Chorus" "Low Tide" "Paper Lanterns" "Static Bloom")
for i in 1 2 3 4; do gen "Aurora Fields" "Morning Light" 2021 Ambient $i "${names[$((i-1))]}" $((220+i*55)) 0xE8A838; done
names=("Neon Alley" "Chrome Heart" "Midnight Run" "Afterglow")
for i in 1 2 3 4; do gen "Velvet Circuit" "Night Drive" 2019 Synthwave $i "${names[$((i-1))]}" $((330+i*40)) 0x6C3FC4; done
names=("Salt Road" "Copper Wire" "Hollow Pines")
for i in 1 2 3; do gen "Aurora Fields" "Field Notes" 2023 Folk $i "${names[$((i-1))]}" $((440+i*30)) 0x2E8B57; done
# synced lyrics sidecar for one track
cat > "$OUT/Aurora Fields/Morning Light/01 - Dawn Chorus.lrc" <<'LRC'
[ti:Dawn Chorus]
[ar:Aurora Fields]
[00:00.50]The sky begins to hum
[00:04.00]A single note, then three
[00:08.00]Light spills across the floor
[00:12.00]And everything is free
[00:16.00]Sing it to the morning
[00:20.00]Sing it to the sea
LRC
echo "Generated $(find "$OUT" -name '*.mp3' | wc -l) tracks in $OUT"
