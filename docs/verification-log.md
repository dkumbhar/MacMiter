# Verification status

There is no downloadable app binary in the source preview. Automated tests use protocol mocks; they do not establish Accessibility authorization, Screen Recording, Dock behavior, VoiceOver output or physical display behavior.

## Current automated results

| Check | Recorded result |
|---|---|
| `./scripts/run_checks.sh` | Passed: public-tree check, `swift test`, `xcodebuild test` and a packaging smoke test. |
| `swift test` | **434 passed in 61 suites** (MacMiterCoreTests) and **28 passed in 6 suites** (MacMiterAppTests). |
| `xcodebuild test -scheme MacMiter-Package -destination 'platform=macOS,arch=arm64'` | **462 passed, 0 failed.** |
| `./scripts/package_app.sh` | Built a local signed `.app`; strict signature verification passed. No binary was uploaded. |

Local toolchain: Xcode 27.3, Swift 6.4, macOS 27, Apple silicon. The compiled deployment target is macOS 14.0; this is not a macOS 14 runtime test.

Hosted CI is paused: the automatic `push` and `pull_request` triggers in `.github/workflows/ci.yml` are commented out. It can still be started by hand from the Actions tab. `./scripts/run_checks.sh` runs the same steps locally, in the same order, and stops at the first failing step. `--quick` runs only the public-tree check and `swift test`.

## Still pending on a real Mac

These are **BLOCKED_MANUAL** until run on a local packaged build:

- Accessibility and optional Screen Recording, foreground dialogs, physical displays, sleep/wake and Launch at Login. See the [test plan](../TEST_PLAN.md) and [feature checks](feature-roadmap-01-09.md).
- [R10](manual-tests/R10-performance-and-accessibility.md): responsiveness with many windows, a hung app, corrupt settings files, save-failure messages and VoiceOver labels.
- [R11](manual-tests/R11-menu-bar-declutter.md): Menu Bar Declutter on macOS 27 and on macOS 26 and earlier.
- [T02](manual-tests/T02-permissions.md): which list the Accessibility link opens on macOS 27.3, and whether "Choose Apps" mode reports as allowed.
- [T07](manual-tests/T07-switcher.md) and [T09](manual-tests/T09-profiles.md): whether ⌃` is free on a given Mac, and the 4 × 3 switcher grid on a real display.
- Edge-drag snapping with overlapping windows.
- Independent security review, Developer ID signing and notarization. See the [release checklist](RELEASE.md).

Record the app commit, OS, display setup, and observed results for hardware tests. Use dummy window titles and clipboard text, and do not attach private desktop data.

## What has been verified, and how

### Performance

Release builds on synthetic workloads on one machine. These are not the named-hardware measurements TEST_PLAN.md requires, and they do not claim any performance target.

| Path | Workload | Before | After |
|---|---|---|---|
| `WindowSearchState` | 10 keystrokes over 2,000 windows | 72.4 ms | 16.3 ms |
| `SwitcherState` | 100 selection steps over 400 windows | 108.9 ms | 1.8 ms |
| `EdgeDragSnappingService` | 1,000 drag events, file-backed stores | 107 ms | 0.3 ms |

Search folds app and title text once per candidate refresh. The switcher caches its filtered list. Edge drag reads snap settings and the active layout once per drag instead of once per event, so a setting changed during a drag applies from the next drag.

### Hardening

- Settings files that cannot be read are set aside as `.unreadable`, `.unreadable.2`, and so on. An earlier backup is never deleted (eight stores).
- A decoded Menu Bar Declutter auto-hide value is clamped to 0–86,400 s, so a corrupt file cannot trap the timer arithmetic.
- Re-registering a Carbon hotkey token unregisters the previous registration.
- Finder: overwrite replaces the destination file, and a paste that fails mid-batch does not re-stage files already moved.
- Accessibility messaging timeouts are set on the focused-application element and the close button. The window-source hub is read under its lock, and concurrent observer attaches for one process keep a single observer.
- `SystemPasteboard` serializes access on a private queue instead of `DispatchQueue.main.sync`, so a busy main thread cannot block clipboard polling.
- `ProfileService.setOverride` re-checks conflicts after its `await` and applies chords through the single reconciliation loop, which every caller awaits.
- Edge-drag snapping moves the window under the point where the drag began, and does nothing when a drag starts on the desktop or an immovable window.
- The legacy workspace capture saves window titles only when asked (`includeTitles`, default off), matching PRIVACY.md.
- Snap settings and layout save failures are reported instead of showing "Saved". Slider saves are coalesced and flushed when Settings closes. The permission re-check after opening System Settings is one cancellable watch.
- Clipboard search cancels a superseded search.
- VoiceOver labels for the margin and gap sliders, layout Use/Active/Delete buttons, module toggles, the clipboard selection trait and colour swatch, and the menu bar separator.

Each bug fix has a regression test that failed against the code before the fix. Tests that guard existing behaviour (search and switcher caches, the event buffer, a reconcile arriving mid-pass) pass on both versions.

### Permissions

- **Screen Recording:** "Request Access" also asks ScreenCaptureKit for shareable content when `CGRequestScreenCaptureAccess()` returns without access, so macOS lists MacMiter under Screen Recording after its one-time prompt has been used. The result is discarded; nothing is captured or logged.
- **Accessibility on macOS 27.3 and later:** the Accessibility list in Privacy & Security only holds assistive technology. Apps that control other apps are added by hand with + under **System & App Protection Override**. MacMiter still checks the permission with `AXIsProcessTrustedWithOptions`. The card's button reads **Add MacMiter…**: it still asks macOS (which may list the app under Recently Requested), opens Privacy & Security, and shows five numbered steps using the exact dialog labels, a note on **Choose Apps**, and a "What MacMiter uses this for" list. Every item in that list is backed by code: the AX window attributes read in `SystemWindowSource`, plus `NSEvent` monitors for modifier keys and pointer drag and move. There is no key-down monitor outside MacMiter's own windows and no network API. macOS shows the same five warnings for every app; MacMiter cannot request less. The flow was confirmed on a Mac running macOS 27.3.
- **Launch at login:** turning the setting on opens System Settings → General → Login Items when macOS reports that the login item needs approval, only in response to that click.

### Shortcuts and the switcher

- Native Mac+ switches with ⌃` and ⌃⇧` by default; Windows Familiar keeps ⌥⇥ / ⌥⇧⇥. The two profiles share no chord.
- Each shortcut can be recorded in Settings → Shortcuts and restored to its default. Recording "Next window" also sets "Previous window" to the same keys plus ⇧, and restoring either restores both.
- A switcher shortcut must hold ⌃, ⌥ or ⌘, so releasing it finishes a switch. Shift alone is refused with a message.
- The switcher footer shows the registered keys and hides the arrow hint when ←/→ with the same modifiers are snap chords. The switcher shows a fixed 4 columns × 3 rows.

### Menu Bar Declutter

On macOS 27, a status item wider than about half the display is dropped from the menu bar instead of laid out (third-party reports), so MacMiter's widening separator cannot hide anything, and it duplicated the system's « overflow button. On macOS 27 and later MacMiter shows neither its separator nor its chevron; the shortcut and toggle do nothing. The Settings card explains the built-in controls (Allow in the Menu Bar, ⌘-drag, the « button) and opens System Settings at `com.apple.ControlCenter-Settings.extension`, the extension that hosts the Menu Bar pane. macOS 26 and earlier keep the separator. No private API is used.

### Test reliability

- Timer, watchdog, permission-event and sleep/wake tests wait on events or bounded deadlines instead of short wall-clock sleeps, so they hold on a loaded CI runner. No assertion was removed or relaxed.
- Pasteboard threading tests check where work runs instead of blocking the main thread, which would stall other suites under `xcodebuild`.

### Signing for local builds

`scripts/package_app.sh` signs with a "MacMiter Local Development" keychain identity when one exists, so macOS keeps Accessibility and Screen Recording grants across rebuilds. Without one, or with `SIGN_IDENTITY=-`, it signs ad-hoc. That identity is self-signed for local development only and is not used for distribution.
