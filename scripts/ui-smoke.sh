#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/build.sh
TORTURE_UI_SMOKE=1 ./scripts/playback-smoke.sh -c release
