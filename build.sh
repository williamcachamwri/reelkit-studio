#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
sdk=$(xcrun --sdk iphoneos --show-sdk-path)
cc=(xcrun --sdk iphoneos clang -target arm64-apple-ios15.1 -isysroot "$sdk" -Wall -Werror -Os -fvisibility=hidden -fno-modules)
"${cc[@]}" -fno-objc-arc -c Core.m -o build/Core.o
for src in Prefs CleanURL LinkWrites Appearance Feed Playback Download Settings Mini Refresh ReelKit; do
    "${cc[@]}" -fobjc-arc -c "${src}.m" -o "build/${src}.o"
done
"${cc[@]}" -dynamiclib \
    build/Core.o build/Prefs.o build/CleanURL.o build/LinkWrites.o \
    build/Appearance.o build/Feed.o build/Playback.o build/Download.o \
    build/Settings.o build/Mini.o build/Refresh.o build/ReelKit.o \
    -framework AVFoundation -framework CoreMedia -framework UIKit \
    -framework Foundation -framework CoreGraphics -framework QuartzCore -framework AVKit \
    -install_name @rpath/ReelKit.dylib -o build/ReelKit.dylib
codesign --force --sign - --timestamp=none build/ReelKit.dylib
codesign --verify --strict build/ReelKit.dylib
