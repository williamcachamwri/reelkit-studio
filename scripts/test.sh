#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
mkdir -p build
cc=(xcrun --sdk macosx clang -Isrc -Wall -Werror)
"${cc[@]}" tests/AppearanceTests.c -o build/appearance-tests && build/appearance-tests
"${cc[@]}" tests/PlaybackTests.c -o build/playback-tests && build/playback-tests
"${cc[@]}" tests/MiniTests.c -o build/mini-tests && build/mini-tests
"${cc[@]}" tests/QuicksnapTests.c -o build/quicksnap-tests && build/quicksnap-tests
"${cc[@]}" tests/SplitTests.c -o build/split-tests && build/split-tests
"${cc[@]}" tests/DanmakuTests.c -o build/danmaku-tests && build/danmaku-tests
"${cc[@]}" -fobjc-arc -framework Foundation tests/DownloadTests.m -o build/download-tests && build/download-tests
"${cc[@]}" -fobjc-arc -framework Foundation src/CleanURL.m tests/StudioTests.m -o build/studio-tests && build/studio-tests
