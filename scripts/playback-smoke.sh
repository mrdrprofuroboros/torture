#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
vlc="${VLC_APP:-/Applications/VLC.app}"
command -v ffmpeg >/dev/null || { echo 'Install ffmpeg to generate the silent synthetic fixture.' >&2; exit 1; }
arch="$(uname -m)"
arches="$(lipo -archs "$vlc/Contents/MacOS/lib/libvlc.dylib")"
if [[ " $arches " != *" $arch "* ]]; then arch=x86_64; fi
flags=(--triple "$arch-apple-macosx13.0")
swift build "${flags[@]}" "$@" --product PlaybackSmoke
bin="$(swift build "${flags[@]}" "$@" --show-bin-path)"
mkdir -p .build/smoke
# Generated pixels, two digital-silence audio tracks and a synthetic caption. Not a torrent.
cat > .build/smoke/captions.srt <<'SRT'
1
00:00:00,000 --> 00:00:20,000
Synthetic subtitle fixture
SRT
ffmpeg -hide_banner -loglevel error -f lavfi -i 'testsrc2=size=640x360:rate=24' \
    -f lavfi -i 'anullsrc=r=48000:cl=stereo' -f lavfi -i 'anullsrc=r=48000:cl=mono' \
    -i .build/smoke/captions.srt -map 0:v -map 1:a -map 2:a -map 3:s \
    -t 20 -c:v libx264 -preset ultrafast -g 24 -pix_fmt yuv420p -c:a aac -c:s srt \
    -metadata:s:a:0 language=eng -metadata:s:a:1 language=fra -metadata:s:s:0 language=eng \
    -y .build/smoke/fixture.mkv
rm -f .build/smoke/playback-url .build/smoke/decoded.png
python3 scripts/fixture_server.py .build/smoke/playback-url &
server=$!
trap 'kill "$server" 2>/dev/null || true' EXIT
for _ in {1..100}; do test ! -s .build/smoke/playback-url || break; sleep 0.05; done
"$bin/PlaybackSmoke" "$vlc" "$(cat .build/smoke/playback-url)/fixture.mkv" "$PWD/.build/smoke/decoded.png"
if [[ "${TORTURE_UI_SMOKE:-0}" == 1 ]]; then
    .build/Torture.app/Contents/MacOS/Torture --ui-smoke "$vlc" "$(cat .build/smoke/playback-url)" "$PWD/.build/smoke/ui"
fi
