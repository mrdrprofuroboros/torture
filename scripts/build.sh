#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
vlc="${VLC_APP:-/Applications/VLC.app}"
lib="$vlc/Contents/MacOS/lib/libvlc.dylib"
if ! test -f "$lib"; then
    echo 'Install VLC 3.x from videolan.org, or set VLC_APP to its .app path.' >&2
    exit 1
fi
arch="$(uname -m)"
arches="$(lipo -archs "$lib")"
if [[ " $arches " != *" $arch "* ]]; then
    if [[ "$arch" == arm64 && " $arches " == *" x86_64 "* ]]; then
        arch=x86_64
        echo 'Installed VLC is Intel-only; building an Intel app (requires Rosetta). Prefer native Apple Silicon VLC.' >&2
    else
        echo 'VLC architecture is incompatible with this machine.' >&2
        exit 1
    fi
fi
flags=(-c release --triple "$arch-apple-macosx13.0")
swift build "${flags[@]}" "$@" --product Torture
bin="$(swift build "${flags[@]}" "$@" --show-bin-path)"
app=.build/Torture.app
mkdir -p "$app/Contents/MacOS"
cp "$bin/Torture" "$app/Contents/MacOS/Torture"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>org.torture.desktop</string>
<key>CFBundleName</key><string>Torture</string>
<key>CFBundleExecutable</key><string>Torture</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.2.0</string>
<key>CFBundleVersion</key><string>2</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsArbitraryLoads</key><true/></dict>
<key>NSLocalNetworkUsageDescription</key><string>Connect to your configured Torznab and TorrServer backends.</string>
</dict></plist>
PLIST
codesign --force --sign - --identifier org.torture.desktop "$app"
printf 'Built %s (%s). Run: open .build/Torture.app\n' "$app" "$arch"
