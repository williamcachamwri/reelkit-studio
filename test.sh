#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
xcrun --sdk macosx clang -Wall -Werror -fno-objc-arc -framework Foundation Tests.m -o build/tests
build/tests
xcrun --sdk macosx clang -Wall -Werror MiniTests.c -o build/mini-tests
build/mini-tests
xcrun --sdk macosx clang -Wall -Werror -fno-objc-arc -framework Foundation Core.m Refresh.m RefreshTests.m -o build/refresh-tests
build/refresh-tests
