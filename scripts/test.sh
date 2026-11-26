#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/smoke
rm -f .build/smoke/base-url
python3 scripts/fixture_server.py .build/smoke/base-url &
server=$!
trap 'kill "$server" 2>/dev/null || true' EXIT
for _ in {1..100}; do
    if test -s .build/smoke/base-url && curl -sf "$(cat .build/smoke/base-url)/fixture.torrent" >/dev/null; then break; fi
    sleep 0.05
done
export TORTURE_FIXTURE_BASE="$(cat .build/smoke/base-url)"
swift test "$@"
