# ReelKit Studio

Dynamic library (`ReelKit.dylib`) targeting Facebook for iOS `579.0.0` (`CFBundleVersion` `1068430959`, arm64). It adds playback, mini player, media saving, feed filtering, appearance, tab bar, and link-cleaning hooks without modifying external central libraries.

## Features

- Playback: speed control (`0.5x` to `3x`), auto-scroll on end/loop, background audio, one-shot sleep timer, resume position, 50-item local watch history, and conflict-free double-tap seek (`-10s` on left 30%, `+10s` on right 30%, native double-tap like in center 40%).
- Picture in Picture: enables Facebook's PiP config flags and falls back to a system `AVPictureInPictureController` when native PiP is unavailable or fails to start within `0.85s`.
- Mini Player: floats across `FBTabBar`, `FBFloatingTabBar`, and `FBNativeTabBar` tab switches, back navigation from Saved/History Reels, and profile pushes. Supports drag, pinch resize, bottom scrubbing, single-tap controls (`-10s`, play/pause, `+10s`, mute, close, auto-hide after `3s`), and double-tap to return to the Reel.
- Downloads: save Reels, feed videos (two-finger long-press), and Stories via `UIActivityViewController`, with an optional quick-HD mode that skips the quality picker.
- Feed and tabs: ad filtering (Reels, Feed, Watch, Stories), PYMK / suggested groups / suggested posts filtering, anti-auto-refresh on News Feed and Reels (keeping manual pull-to-refresh), and tab bar hiding/reordering across all three tab bar classes.
- Appearance and links: OLED black dark-mode surface overrides, HDR disable (SDR), Reels clear mode, and clipboard tracking-parameter stripping on outbound Facebook share URLs (`fbclid`, `mibextid`, `utm_*`, etc.). The clipboard is never read.
- Settings: native-style Facebook Settings sheet opened from the gear button in Reels, the PiP button menu, or a two-finger long-press on the tab bar.

## Build and test

Requires macOS with Xcode command line tools (iOS SDK + macOS SDK).

```bash
bash build.sh
```

`build.sh` compiles `Core.m` under MRC and the remaining 11 modules under ARC with `-target arm64-apple-ios15.1 -Wall -Werror -Os`, links against Apple system frameworks with install name `@rpath/ReelKit.dylib`, ad-hoc signs `build/ReelKit.dylib`, and checks `codesign --verify --strict`.

Run the host unit tests on macOS:

```bash
xcrun --sdk macosx clang -Wall -Werror AppearanceTests.c -o build/appearance-tests && build/appearance-tests
xcrun --sdk macosx clang -Wall -Werror PlaybackTests.c -o build/playback-tests && build/playback-tests
xcrun --sdk macosx clang -Wall -Werror MiniTests.c -o build/mini-tests && build/mini-tests
xcrun --sdk macosx clang -Wall -Werror -fobjc-arc -framework Foundation DownloadTests.m -o build/download-tests && build/download-tests
xcrun --sdk macosx clang -Wall -Werror -fobjc-arc -framework Foundation CleanURL.m StudioTests.m -o build/studio-tests && build/studio-tests
```

`test.sh` runs `Tests.m`, `MiniTests.c`, and `RefreshTests.m`.

## Packaging

To inject `build/ReelKit.dylib` into the matching decrypted Facebook `579.0.0` IPA (without an existing `ReelKit` load command):

```bash
python3 package.py /path/to/Facebook-579.0.0.ipa ./Facebook-579-ReelKit-Studio.ipa
```

`package.py` checks the exact input SHA-256, appends one `LC_LOAD_DYLIB` entry for `@rpath/ReelKit.dylib` in header padding, copies the dylib into `Payload/Facebook.app/Frameworks/`, ad-hoc signs the bundle, and verifies zip CRCs.

To update an existing installation without losing login state, replace `Frameworks/ReelKit.dylib` and re-sign with the exact same `CFBundleIdentifier` and signing certificate (`Team ID` / Keychain access groups).

## Caveats

- All Objective-C selectors, type encodings, and `TapScreenEdgeDirection` enum values (`0` forward, `1` rewind, `2` none) are verified statically against Facebook `579.0.0` (`1068430959`) `FBSharedFramework`. Other versions are skipped by the constructor guard.
- Host unit tests validate pure C/Foundation logic only; runtime behavior inside Facebook must be verified on an iOS device.
- This repository contains source code, tests, and tooling only - no Facebook binaries or `.ipa` files.
