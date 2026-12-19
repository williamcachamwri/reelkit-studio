# ReelKit Studio

Dynamic library (`ReelKit.dylib`) targeting Facebook for iOS `579.0.0` (`CFBundleVersion` `1068430959`) and `590.1.0` (`CFBundleVersion` `1136033637`, arm64). It adds playback, mini player, media saving, feed filtering, appearance, tab bar, and link-cleaning hooks without modifying external central libraries.

## Features

- Playback: speed control (`0.5x` to `3x`), auto-scroll on end/loop, background audio, one-shot sleep timer, resume position, 50-item local watch history with saved HTTPS playback URLs and a standalone `RSHistoryPlayerViewController` (avoiding Facebook's `fb://shorts` routing into Reels for you), and conflict-free double-tap seek (`-10s` on left 30%, `+10s` on right 30%, native double-tap like in center 40%).
- Picture in Picture: enables Facebook's PiP config flags and falls back to a system `AVPictureInPictureController` when native PiP is unavailable or fails to start within `0.85s`.
- Mini Player: floats across `FBTabBar`, `FBFloatingTabBar`, and `FBNativeTabBar` tab switches, back navigation from Saved/History Reels, and profile pushes. Backing out of a watch-history Reel pins its mini player across `viewWillDisappear:`/`viewDidAppear:` transitions and pauses the underlying video player until closed or restored. Supports drag, pinch resize, bottom scrubbing, single-tap controls (`-10s`, play/pause, `+10s`, mute, close, auto-hide after `3s`), and double-tap to return to the Reel.
- Downloads: save Reels, feed videos (two-finger long-press), and Stories via `UIActivityViewController`, with an optional quick-HD mode that skips the quality picker.
- Feed and tabs: ad filtering (Reels, Feed, Watch, Stories), PYMK / suggested groups / suggested posts filtering, anti-auto-refresh on News Feed and Reels (keeping manual pull-to-refresh), and tab bar hiding/reordering across all three tab bar classes.
- Appearance and links: OLED black dark-mode surface overrides, HDR disable (SDR), Reels clear mode, and clipboard tracking-parameter stripping on outbound Facebook share URLs (`fbclid`, `mibextid`, `utm_*`, etc.). The clipboard is never read.
- Quicksnap: lazy-loaded `FBCameraFramework` hooks that disable `MSGQuicksnapScreenCaptureProtection` (gating flags, `isProtectionActive`, and `secureTextField.secureTextEntry`) and add a `PHPickerViewController` library picker to `MSGQuicksnapCreationViewControllerSwift` with an interactive `1:1` square crop preview masked by Facebook's own squoval/squircle path.
- Settings: native-style Facebook Settings sheet opened from the gear button in Reels, the PiP button menu, or a two-finger long-press on the tab bar.

## Repository layout

- `src/` - Objective-C / C dylib source files and pure policy headers.
- `tests/` - Host-side macOS unit tests for policy, link cleaning, and hook checks.
- `scripts/` - `build.sh`, `test.sh`, and `package.py`.
- `tools/` - Mach-O inspection helpers (`methods.py`, `calls.py`).
- `docs/` - Verified Facebook `579.0.0` method and call-site notes.

## Build and test

Requires macOS with Xcode command line tools (iOS SDK + macOS SDK).

```bash
bash scripts/build.sh
bash scripts/test.sh
```

`scripts/build.sh` compiles `src/Core.m` under MRC and the remaining 12 modules under ARC with `-target arm64-apple-ios15.1 -Wall -Werror -Os`, links against Apple system frameworks (including `PhotosUI` and `CoreVideo`) with install name `@rpath/ReelKit.dylib`, ad-hoc signs `build/ReelKit.dylib`, and checks `codesign --verify --strict`.

`scripts/test.sh` runs the host unit tests (`AppearanceTests.c`, `PlaybackTests.c`, `MiniTests.c`, `QuicksnapTests.c`, `DownloadTests.m`, and `StudioTests.m`).

## Packaging

To inject `build/ReelKit.dylib` into a reviewed decrypted Facebook `579.0.0` or `590.1.0` IPA (without an existing `ReelKit` load command):

```bash
python3 scripts/package.py /path/to/Facebook-590.1.0.ipa ./Facebook-590.1.0-ReelKit-Studio.ipa
```

`scripts/package.py` checks the input SHA-256 against the supported `579.0.0` and `590.1.0` archives, appends one `LC_LOAD_DYLIB` entry for `@rpath/ReelKit.dylib` in header padding, copies the dylib into `Payload/Facebook.app/Frameworks/`, ad-hoc signs the bundle, and verifies zip CRCs.

To update an existing installation without losing login state, replace `Frameworks/ReelKit.dylib` and re-sign with the exact same `CFBundleIdentifier` and signing certificate (`Team ID` / Keychain access groups).

## Caveats

- Objective-C selectors and type encodings are verified statically against Facebook `579.0.0` (`1068430959`) and `590.1.0` (`1136033637`). In `590.1.0`, `Core.m` adds the 80-byte `FBPandoTree` encoding (`SubscribingActiveFieldsProviderCache`) and `_tryInsertAdForCurrentVideoID:afterSelectedEpisode:`, while `Refresh.m` adds `didBecomeActive` on `FBVideoHomeBackgroundAppRefreshTrigger`; `FBVideoHomeTabExitRefreshTrigger` and `FBVideoHomeTabIFUSwipeRefreshTrigger` are no longer present in `590.1.0` and are skipped safely. Other versions are skipped by the constructor guard.
- Host unit tests validate pure C/Foundation logic only; runtime behavior inside Facebook must be verified on an iOS device.
- This repository contains source code, tests, and tooling only - no Facebook binaries or `.ipa` files.
