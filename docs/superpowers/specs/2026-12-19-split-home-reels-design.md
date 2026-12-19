# Split Home and Reels View Design

## Intent
Let the user watch live Reels and browse live News Feed (Home) at the same time in a top/bottom split screen inside Facebook for iOS (`579.0.0` and `590.1.0`).

## Goals, Non-Goals, Anti-Goals
- **Goals:**
  - Mount the real Facebook Home and Reels tab view controllers simultaneously in one full-screen container (`RSSplitViewController`).
  - Provide a thin draggable center divider (`30 pt` tall) to resize panes between `28%` and `72%`, persisted across launches.
  - Provide one-tap controls on the divider: swap top/bottom (`Reels` on top by default), audio focus toggle (`Reels` unmuted / `Home` muted by default), and close (`✕`).
  - Preserve scroll positions and navigation stacks cleanly when entering and exiting split mode.
  - Keep Mini Player suppressed while split mode is open (Reels is already visible on screen).
- **Non-Goals:**
  - Running arbitrary tab combinations (e.g. Marketplace + Notifications) in v1.
  - Replacing Facebook's native player or re-implementing a custom Reels feed.
- **Anti-Goals:**
  - Destroying or evicting either cached tab VC while split mode is active.
  - Breaking normal single-tab switching, Mini Player, or History standalone playback when split mode is off.
  - Leaving orphaned child VCs attached to the dismissed split modal after close.

## Verified Facebook Runtime Facts (`579.0.0` and `590.1.0`)
- `FBTabBarAndContentViewController`: `contentViewController`, `setContentViewController:`, `tabBarViewController`.
- `FBTabBarViewController`: ivar `_appSectionManager` (`FBAppSectionManager *`), `tabBar`.
- `FBAppSectionManager`: `availableTabs` (`590.1.0`) / `tabs` (`579.0.0`), `defaultTab`, `viewControllersForAppSection:`, `evictStaleViewControllers`, `_evictTabViewControllers`.
- `FBVideoPlaybackController`: `mute` (`B16@0:8`), `setMuted:callsite:reason:` (`v36@0:8B16@20@28`), `pauseFromCallsite:` (`v24@0:8@16`).
- Tab VC identification uses runtime class containment (`FBNewsFeedViewController` vs `FBVideoHomeUnifiedPlayerViewController`) rather than hardcoded bookmark IDs.

## Approaches Considered
1. **Option A — Reparent live Home + Reels tab VCs (selected):** Moves Facebook's actual Home and Reels navigation/content VCs into `RSSplitViewController` using standard UIKit containment, then restores them cleanly on close. Gives genuine infinite Reels scrolling and native News Feed interaction. Trade-off: Facebook was not engineered for two live tabs at once, so autoplay audio, nested pushes, and keyboard handling need guards and real-device tuning.
2. **Option B — Live Home + standalone `AVPlayer` Reels overlay (rejected by user):** Lower risk because only one native tab runs, but cannot scroll an infinite Reels feed or use native Like/Comment controls.

## Design (My Calls Marked Clearly)
- **Presentation (my call):** Present `RSSplitViewController` with `UIModalPresentationFullScreen` from the active `FBTabBarAndContentViewController`. Hiding the bottom tab bar maximizes height for both panes while keeping clean ownership boundaries.
- **Entry points (my call):**
  - Action row `"Chia đôi Home và Reels"` in `RSSettings` (closes Settings and opens Split).
  - Toggle action in the PiP button long-press menu (`RK579Button`).
  - Optional `rectangle.split.1x2` overlay button on Reels (controlled by new pref `splitButton`, default `NO` to avoid cluttering Reels until opted in; can be flipped on in Settings).
- **Tab acquisition & lazy cold-start handling:**
  - Observe `FBTabBarAndContentViewController - setContentViewController:` to remember weak references to the last seen Home VC stack and Reels VC stack.
  - When entering Split, fill any missing reference from `FBAppSectionManager` (`viewControllersForAppSection:` across `availableTabs`/`tabs`, preferring `defaultTab` for Home).
  - If Reels has not been created yet since cold launch, show a clear notice asking the user to open the Reels tab once (avoids fragile blind programmatic tab switching during launch).
- **Layout & gestures:**
  - `topPane` (`clipsToBounds = YES`), `dividerBar` (`30 pt`, OLED/dark-aware surface, subtle grab capsule), `bottomPane` (`clipsToBounds = YES`).
  - Safe-area handling: top pane clears `safeAreaInsets.top` (Dynamic Island / status bar) without bottom home-indicator padding; bottom pane clears `safeAreaInsets.bottom` without top status-bar padding.
  - `dividerBar` pan gesture clamps ratio via pure C helper `rsSplitClampRatio(ratio)` to `[0.28, 0.72]` and saves on gesture end (`ReelKit579.splitRatio`, `ReelKit579.splitReelsTop`).
  - Controls: `⇅` swaps panes with short spring/ease animation; speaker icon cycles audio focus between **Reels** (default) and **Home** using `FBVideoPlaybackController - setMuted:callsite:reason:`; `✕` exits Split.
- **Lifecycle & conflict guards:**
  - Block `FBAppSectionManager - _evictTabViewControllers` and `evictStaleViewControllers` while `RSSplitIsActive()`.
  - Guard `RKMiniAppear` / `RKMiniDisappear` / `RKMiniWillDisappear` in `src/Mini.m` while `RSSplitIsActive()` so no floating Mini Player appears over Split.
  - Pause/restore `setContentViewController:` calls from `FBTabBarAndContentViewController` if Facebook tries to replace the container while Split holds its children.
  - On `✕` (or memory/account-switch teardown), cleanly detach both child VCs and re-attach the previously active tab stack back to `FBTabBarAndContentViewController` via `setContentViewController:` (and restore the inactive tab's original parent if any, without losing its stack).
- **Files planned:**
  - `src/SplitRules.h` (pure C ratio clamping & pane frame math, host-testable)
  - `tests/SplitTests.c` (unit tests for clamping, divider bounds, safe-area math)
  - `src/Split.m` (tab cache, eviction/audio/container guards, `RSSplitViewController`, `RSInstallSplit`, `RSPresentSplit`, `RSSplitIsActive`)
  - `src/Studio.h` (declare `RSInstallSplit`, `RSPresentSplit`, `RSSplitIsActive`)
  - `src/Mini.m` (guard floating mini player while `RSSplitIsActive()`)
  - `src/Settings.m` (add `"Chia đôi Home và Reels"` action row and `"splitButton"` toggle)
  - `src/ReelKit.m` (call `RSInstallSplit()`, add menu action and optional overlay button)
  - `scripts/build.sh` and `scripts/test.sh` (add `Split.m` and `SplitTests.c`)

## Known Risks (Needs iPhone Verification)
- **Autoplay video audio in Home pane:** We mute controllers belonging to the muted pane via `setMuted:callsite:reason:`, and we need to verify on device that Facebook's audio session doesn't pause Reels when a Home video scrolls into view.
- **Nested navigation / modal presentation:** Tapping Comments, Profile, or Reels details inside one half-height pane pushes onto that pane's own `UINavigationController`; some full-screen Facebook modals may cover both panes.
- **Keyboard handling:** Typing a comment or search in the bottom pane may need the keyboard to overlap rather than crush both panes to zero height.
- **Static vs runtime:** `FBTabBarAndContentViewController` internal layout when re-attaching `contentViewController` after dismissing Split needs live iPhone testing.
