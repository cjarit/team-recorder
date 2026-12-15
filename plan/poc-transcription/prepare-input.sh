#!/bin/bash
# Run: bash prepare-input.sh "<two-track recording>.m4a" <out-dir>
# Makes, from ONE two-track recording (recorded with SKIP_MIXDOWN=1):
#   <out-dir>/two-track/<stem>_app.wav + <stem>_mic.wav   (arm b; track 1 = system/others, track 2 = mic/me)
#   <out-dir>/mono/<stem>.m4a                             (arm a; our own --mixdown on a copy)
set -euo pipefail
src="$1"; out="$2"
here="$(cd "$(dirname "$0")" && pwd)"
recorder="$here/../../recorder/recorder"
n=$(ffprobe -v error -select_streams a -show_entries stream=index -of csv=p=0 "$src" | wc -l | tr -d ' ')
[ "$n" = "2" ] || { echo "FAIL: expected 2 audio tracks, found $n"; exit 1; }
stem="$(basename "$src" .m4a)"
mkdir -p "$out/two-track" "$out/mono"
ffmpeg -v error -y -i "$src" -map 0:a:0 -ac 1 -ar 16000 -c:a pcm_s16le "$out/two-track/${stem}_app.wav"
ffmpeg -v error -y -i "$src" -map 0:a:1 -ac 1 -ar 16000 -c:a pcm_s16le "$out/two-track/${stem}_mic.wav"
cp "$src" "$out/mono/$stem.m4a"
"$recorder" --mixdown "$out/mono/$stem.m4a"
m=$(ffprobe -v error -select_streams a -show_entries stream=index -of csv=p=0 "$out/mono/$stem.m4a" | wc -l | tr -d ' ')
[ "$m" = "1" ] || { echo "FAIL: mixdown left $m tracks"; exit 1; }
for f in "$out/two-track/${stem}_app.wav" "$out/two-track/${stem}_mic.wav" "$out/mono/$stem.m4a"; do
  printf '%s  %ss\n' "$(basename "$f")" "$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$f")"
done
echo OK
