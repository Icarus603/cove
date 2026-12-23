# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

Cove is a macOS 14+ (Apple Silicon) menu-bar app that turns the notch into a tabbed dashboard (Home, Shelf, Player, Photos, Markets). It is a heavily modified fork of Boring Notch; the Xcode project, scheme and source folder are still named `boringNotch`.

## Commands

- Build Debug: `./scripts/build-debug.sh` → `.build/xcode/Build/Products/Debug/Cove.app`. It signs with the local "Cove Local Signing" certificate so macOS keeps Accessibility and similar grants across rebuilds. Never pass `CODE_SIGNING_ALLOWED=NO` when building `Cove.app` for debugging or live testing.
- Before launching the Debug `Cove.app`, stop any running `/Applications/Cove.app` or stale Debug instance with `scripts/stop-cove.sh` (asks each app to quit, then stops its XPC helper and the perl media adapter that a bare `pkill` leaves orphaned, and checks nothing is left; `scripts/stop-cove.sh Debug` touches only Debug builds).
- Package SPM tests: `swift test --package-path Packages/NotchKit`. One test: add `--filter <TestName>`.
- Logic tests that compile a single source file with its checks, no Xcode: `scripts/test-player.sh` (`PlayQueue.swift`), `scripts/test-indicators.sh` (Markets `Indicators.swift`), `scripts/test-candle-interval.sh` (`CandleInterval.swift`, run in three time zones). `scripts/test-playback-rule.sh` (`PlaybackRule.swift`, which source gets paused when another starts). `scripts/test-screenshots.sh` (screenshot folder and freshness rules), `scripts/test-agent-cleanup.sh` (`RemovedAgentsCleanup.swift`, the one-time removal of the old Agents hooks), `scripts/test-system.sh` (System readings). `scripts/test-viewer.sh` (`ViewerFiles.swift`, what the file viewer opens and which files its arrows go through). The test sources live in `scripts/tests/` and are copied to `main.swift` for compilation.
- `scripts/check-accent.sh` fails on any use of the system accent colour (`controlAccentColor`, `Color.accentColor`, …) and on window roots without `.coveAccent()`. Use `Color.effectiveAccent` / `NSColor.effectiveAccent`, and put `.coveAccent()` on the root of every new window or panel.
- `scripts/shots.sh [Tab,Tab]` runs a Debug build and writes real screen captures to `build/shots` (needs Screen Recording; `COVE_SHOT_*` env vars select scenarios). Prefer headless tests first and avoid looping on-screen runs.
- Release only through `scripts/release.sh <version> "<summary>" [notes file]`: it must run on `main` with a clean tree, runs the accent check, NotchKit tests and `scripts/test-*.sh`, then builds, signs, tags, pushes and publishes. Never force-push a tag.

## Architecture

- `boringNotch/` is the app target. Entry points: `boringNotchApp.swift`, `ContentView.swift` (the notch UI) and `BoringViewCoordinator.swift` (shared view state). `boringNotch/modules/` holds per-feature code (Player, Photos, Markets, SettingsPages) plus `modules/App` for `AppDelegate` extensions (window, keyboard, drag detection). Put new files in `modules/`, not in the legacy top-level folders.
- `managers/` wraps system services (media, calendar, battery, volume, brightness, webcam); `MediaControllers/` abstracts the music backends.
- `Packages/` are local SPM packages: `NotchKit` (the `NotchModule` protocol, `ModuleRegistry` and keyboard handling that features plug into).
- `modules/Viewer/` shows files opened from outside Cove (Finder, `open`): `AppDelegate.application(_:open:)` → `FileViewerController.open`, one window per opening. It has its own throw-away `PlayerLibrary` and a `PlayerEngine` per window, so nothing enters the user's libraries; the types are declared in `Info.plist` and `DefaultViewer.swift` makes Cove the default.
- Library data (Player, Photos) stores file paths and security-scoped bookmarks, never copies of files; removing an item from a library must not delete the file.
- Debug/test hooks: `UISnapshot.runIfRequested()` in the app launch path renders off-screen snapshots when `COVE_SHOT_*` env vars are set; `COVE_PLAYER_SANDBOX` redirects Player storage.
- UI must be consistent across modules: copy the Player window's skeleton for new windows, and take the accent from a single source.
- Localization is in `Localizable.xcstrings` (and `InfoPlist.xcstrings`); do not edit translations in code PRs.

## Guardrails

- Screenshot-thumbnail drags into the Shelf: macOS (`screencaptureui` + WindowManager) closes each drag's connection about 3.0 s after that drag ends, and WindowManager reads a close as the end of the *current* drag of the same app. A thumbnail drag that is still running at that moment is cancelled (Cove sees `entered`, then `exited`, no `prepare`; the screenshot slides away and is deleted). This is not Cove's doing and cannot be fixed here; waiting 3 s between thumbnail drags avoids it. The Shelf setting "Send screenshots straight to the shelf" (`ScreenshotShelfWatcher`) avoids the drag: it points `com.apple.screencapture` `location-screenshot` (the plain `location` key is ignored by current macOS; found by diffing the plist after choosing a folder in ⌘⇧5 Options) at `~/Library/Application Support/Cove/Screenshots` and `location-screenrecording` (recordings too) and turns `show-thumbnail` on (the thumbnail stays; one left alone is saved into that folder when it times out, one dragged away goes where it is dropped), shelves every file landing there as a temporary item (deleted on removal), and restores the original values (kept in Defaults) when switched off or on quit. With the thumbnail on, macOS writes the file only when the thumbnail is dragged, so the CLI `screencapture path` is not a valid test of the real flow. The thumbnail writes each capture into a temporary `NSIRD_screencaptureui_*` folder first; dragged thumbnails often leave it behind and macOS moves it into `~/.Trash/Recovered files` at the next restart. At launch `ScreenshotShelfWatcher.sweepRecoveredFiles()` deletes those folders and any other empty `NSIRD_*` temporary folder (xcodebuild and swift-test leave hundreds), and the `Recovered files` folder once nothing else is in it, again 90 s later. Check `log show --predicate 'subsystem == "app.cove.notch"'` for `drop:` lines before touching `NotchDropHandler`.
- Keep the 7-step `OnboardingView` flow intact unless explicitly asked to change it.
- Debug builds must use the shared "Cove Local Signing" certificate (`Identifier=app.cove.notch`) so macOS keeps Accessibility ("Replace system HUD") and Automation grants across rebuilds.

## Workflow

- Cove itself is developed directly on `main` (there is no local `dev` branch, and `release.sh` requires `main`). The upstream Boring Notch contribution rules, base code PRs on `dev` and documentation on `main`, apply only to PRs sent upstream.
- Do not change translations in a PR; submit translations through Crowdin instead.
