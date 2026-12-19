# Split Home and Reels Implementation Plan

> **For agentic workers:** Executing inline in this session task-by-task using TDD for the pure layout math and strict `-Wall -Werror -Os` builds.

**Goal:** Add a top/bottom split view hosting Facebook's real Home (News Feed) and Reels view controllers simultaneously inside `RSSplitViewController`, with draggable resize, swap, audio focus toggle, and clean exit restoration.

**Architecture:** `src/SplitRules.h` holds pure C ratio-clamping and frame-layout math tested on macOS. `src/Split.m` caches Home/Reels tab VC stacks from `FBTabBarAndContentViewController` and `FBAppSectionManager`, blocks tab eviction while active, mutes the unfocused pane's `FBVideoPlaybackController`, presents `RSSplitViewController` full-screen with standard UIKit containment, and restores the original parent stack on close. `src/Mini.m`, `src/Settings.m`, and `src/ReelKit.m` wire entry points and conflict guards.

**Tech Stack:** Objective-C (ARC), UIKit, pure C11 helpers, Clang `arm64-apple-ios15.1` (`-Wall -Werror -Os`), macOS host unit tests.

**Spec:** [2026-12-19-split-home-reels-design.md](../specs/2026-12-19-split-home-reels-design.md)

## Global Constraints
- Support both Facebook `579.0.0` (`1068430959`) and `590.1.0` (`1136033637`).
- Guard every Facebook ObjC call with `RKMatch`.
- Commit each changed file individually with no scope in commit titles.
- Never fabricate selectors; use only verified selectors from the spec (`availableTabs`/`tabs`, `defaultTab`, `viewControllersForAppSection:`, `evictStaleViewControllers`, `_evictTabViewControllers`, `setContentViewController:`, `setMuted:callsite:reason:`, `pauseFromCallsite:`).
- Compile cleanly under `-Wall -Werror -Os` with `codesign --verify --strict`.

## Review Focus
- Non-finite (`NaN`, `inf`) or out-of-range split ratios/heights must fall back to `0.5` and clamp to `[0.28, 0.72]` with non-negative pane heights.
- Divider pan calculation with tiny container height (e.g. during rotation or split transition) must never produce negative height or divide by zero.
- Exiting split mode or dismissing programmatically must re-attach both Home and Reels VCs without double-parenting or losing `contentViewController`.
- While split mode is active, `FBAppSectionManager` eviction methods and `RKMini*` floating mini-player hooks must be no-ops.
- Opening split before the Reels tab has ever been visited must fail softly with a toast instead of crashing or hijacking tab selection.

---

### Task 1: Pure Split Layout Rules & Unit Tests
**Files:**
- Create: `src/SplitRules.h`
- Create: `tests/SplitTests.c`
- Modify: `scripts/test.sh`

**Interfaces:**
- Produces: `static inline double rsSplitClampRatio(double ratio)`
- Produces: `static inline bool rsSplitLayout(double totalHeight, double topSafe, double bottomSafe, double dividerHeight, double ratio, double *topY, double *topH, double *divY, double *botY, double *botH)`
- Produces: `static inline double rsSplitRatioFromTouch(double touchY, double totalHeight, double topSafe, double bottomSafe, double dividerHeight)`

- [ ] **Step 1:** Write `tests/SplitTests.c` asserting clamping (`0.1 -> 0.28`, `0.9 -> 0.72`, `NaN/inf -> 0.5`), standard layout bounds (`topY`, `topH`, `divY`, `botY`, `botH` contiguous without overlap or negative heights), tiny container rejection (`totalHeight < 200`), and touch-to-ratio conversion including zero/tiny usable height.
- [ ] **Step 2:** Add `SplitTests.c` to `scripts/test.sh` and confirm it fails before `src/SplitRules.h` exists.
- [ ] **Step 3:** Implement `src/SplitRules.h`.
- [ ] **Step 4:** Run `bash scripts/test.sh` and confirm PASS.

### Task 2: Split Container & Runtime Guards
**Files:**
- Create: `src/Split.m`
- Modify: `src/Studio.h`
- Modify: `scripts/build.sh`

**Interfaces:**
- Consumes: `SplitRules.h`, `Core.h`, `Studio.h` (`RSOn`, `RSNotice`, `RSFBSurface`, `RSFBText`, `RSFBSubtext`, `RSFBDivider`, `RSFBBlue`)
- Produces: `void RSInstallSplit(void)`, `void RSPresentSplit(void)`, `BOOL RSSplitIsActive(void)`

- [ ] **Step 1:** Declare `RSInstallSplit`, `RSPresentSplit`, `RSSplitIsActive` in `src/Studio.h`.
- [ ] **Step 2:** Implement `src/Split.m`:
  - Hook `FBTabBarAndContentViewController - setContentViewController:` to record weak refs to `tabHost`, `homeVC`, `reelsVC` by recursive child VC class check (`FBNewsFeedViewController` vs `FBVideoHomeUnifiedPlayerViewController`), and guard unwanted tab replacement while `RSSplitIsActive()`.
  - Hook `FBAppSectionManager - _evictTabViewControllers` and `evictStaleViewControllers` to skip eviction while `RSSplitIsActive()`.
  - Hook `FBVideoPlaybackController - setMuted:callsite:reason:` and `playFromCallsite:`? (Wait: check `playFromCallsite:` signature? Better: check `setMuted:callsite:reason:` and `playerStateUpdatedForDidStartPlayEvent:loggingContext:playContext:` OR simply hook `setMuted:callsite:reason:` plus enforce mute when panes switch / toggle / enter split via recursive VC/playback search — keeping audio focus rock-solid without unverified hooks!).
  - Implement `RSSplitViewController` (`UIModalPresentationFullScreen`, top/bottom clipped panes, `30pt` divider bar with drag pan, `⇅` swap, `🔊/🔇` audio focus toggle defaulting to Reels audio ON / Home muted, `✕` close button).
  - Properly adjust `additionalSafeAreaInsets` on top and bottom child VCs so neither pane double-pads the middle divider.
  - On close (`✕`), cleanly detach both child VCs, restore `activeOrigVC` into `tabHost` via original `setContentViewController:` IMP, restore `home`/`reels` parent references if non-host container existed, unmute Home controllers muted by Split, and dismiss `RSSplitViewController`.
- [ ] **Step 3:** Add `Split` to `scripts/build.sh`.

### Task 3: Mini Player Guard & Entry Points
**Files:**
- Modify: `src/Mini.m`
- Modify: `src/Settings.m`
- Modify: `src/ReelKit.m`

- [ ] **Step 1:** Guard `RKMiniAppear`, `RKMiniWillDisappear`, `RKMiniDisappear` (and `show`) in `src/Mini.m` when `RSSplitIsActive()`.
- [ ] **Step 2:** Add `"split"` action row (`"Chia đôi Home và Reels"`) and `"splitButton"` toggle (`"Hiện nút chia đôi trên Reels"`) to `src/Settings.m`.
- [ ] **Step 3:** Call `RSInstallSplit()` in `src/ReelKit.m`, add `"Chia đôi Home và Reels"` action to `RK579Button`'s menu, and show the optional `rectangle.split.1x2` overlay button when `RSOn(@"splitButton")` is enabled.

### Task 4: Build, Test, Package, Commit, Push
- [ ] **Step 1:** Run `bash scripts/build.sh && bash scripts/test.sh` (all 7 tests pass, zero warnings).
- [ ] **Step 2:** Package `/Users/wica/Downloads/fbb.ipa` -> `/Users/wica/Documents/Codex/2026-12-19/new-chat-7/outputs/Facebook-590.1.0-ReelKit-Studio.ipa` via `scripts/package.py`, copy `build/ReelKit.dylib` to outputs, verify CRCs & SHA-256.
- [ ] **Step 3:** Commit each created/modified file individually (no scope in commit titles, Torvalds-style plain text) and push to `origin main`.
