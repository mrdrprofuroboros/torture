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
# Generated pixels, no downloaded media and no audio track. Not a torrent.
ffmpeg -hide_banner -loglevel error -f lavfi -i 'testsrc2=size=640x360:rate=24' \
    -t 10 -an -c:v libx264 -preset ultrafast -g 24 -pix_fmt yuv420p -y .build/smoke/fixture.mkv
rm -f .build/smoke/playback-url .build/smoke/decoded.png
python3 scripts/fixture_server.py .build/smoke/playback-url &
server=$!
trap 'kill "$server" 2>/dev/null || true' EXIT
for _ in {1..100}; do test ! -s .build/smoke/playback-url || break; sleep 0.05; done
"$bin/PlaybackSmoke" "$vlc" "$(cat .build/smoke/playback-url)/fixture.mkv" "$PWD/.build/smoke/decoded.png"
