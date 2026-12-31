# Source and binary release checklist

`LICENSE_COMPLIANCE.md` sets the gate: **no public binary until every item below is done and a human approves.**
The MIT source snapshot is approved for public publication. A signed, notarized binary is **blocked** on the on-device, review and distribution gates below.

## Build from source (reproducible)
```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer   # if xcode-select points at Command Line Tools
swift build -c release            # product: .build/release/MacMiterApp
./scripts/run_checks.sh          # swift test, xcodebuild test, public-tree check, packaging smoke test

# Standalone local application bundle packaging:
./scripts/package_app.sh          # product: build/MacMiter.app (bundle ID: org.macmiter.app)
# Signed with a "MacMiter Local Development" keychain identity when one exists, so macOS keeps
# permissions across rebuilds; otherwise ad-hoc. SIGN_IDENTITY overrides either.
```
The bundle takes its minimum OS from `Package.swift`: **macOS 14.0**. This is a verified deployment target, not a claim that the feature matrix has been tested on macOS 14 hardware.

MacMiter uses the `MacMiter.app` bundle name, `org.macmiter.app` bundle identifier, and `~/Library/Application Support/MacMiter/` settings path. The Swift executable product and packaged executable are both `MacMiterApp`. The Swift library and test targets are `MacMiterCore` and `MacMiterCoreTests`. Set `MACMITER_BUILD_DIR` to package into an alternate folder. The packager is ad-hoc by default; select another identity explicitly with `SIGN_IDENTITY`. The packaging command alone does not notarize a release.

Toolchain used for verification: Xcode 27.3, macOS 27.2, Apple silicon. There are no
dependencies to fetch, so a build needs only Xcode.

## Version mapping for future binaries
- Tag the release commit (`git tag -s vX.Y.Z`) and publish the source archive for exactly that tag
  (`git archive --format=tar.gz --prefix=macmiter-vX.Y.Z/ vX.Y.Z`).
- The release notes must state the tag, commit SHA and the Xcode build used, so a binary maps to its source.
- Include the complete MIT `LICENSE` (copyright, permission and warranty terms), `THIRD_PARTY_NOTICES.md`, and the artwork dedication in the binary bundle.

## Gate status
| Gate | Status |
|---|---|
| Complete MIT license | Done (`LICENSE`); see [license compliance](../LICENSE_COMPLIANCE.md) |
| `THIRD_PARTY_NOTICES.md` | Done: no third-party code or assets |
| [Dependency and tooling inventory](../OPEN_SOURCE_DEPENDENCIES.md) | No bundled third-party dependencies; build and CI tooling listed separately |
| Source-level license audit before importing anything | Not needed: nothing was imported |
| Source archive and build instructions | Instructions above; archive is produced at tag time |
| Security review | Self-review done, `docs/security-review.md`; independent review **pending** |
| Automated tests | See `docs/verification-log.md` |
| Manual acceptance on a real Mac (AC-01 to AC-18) | **BLOCKED_MANUAL**: scripts in `docs/manual-tests/` |
| App bundle (`.app`, `Info.plist`, bundle id, icon) | Local ad-hoc signed `.app` bundle created via `scripts/package_app.sh` (`build/MacMiter.app`, `org.macmiter.app`). Original Split Pane app icon is bundled (`Resources/MacMiter.icns`). |
| Launch at login | Implemented as an opt-in setting using `SMAppService.mainApp`; [real login/logout acceptance](manual-tests/launch-at-login.md) is **BLOCKED_MANUAL**. |
| Developer ID signing, hardened runtime, notarization | **BLOCKED**: needs the owner's Apple Developer credentials. Local packaging uses ad-hoc signing (`codesign -s -`). Do not commit certificates or profiles (`.gitignore` blocks them). |
| Updater | None by design (a network feature, out of the MVP). Users update by downloading a new release |
| Owner approval for MIT source publication | **Confirmed**. This is not binary-release sign-off. |

## Known limitations to state in the release notes
- **Dock lock experiment:** Experimental, off by default, and observation only (`docs/dock-lock.md`). Does not warp or trap pointer.
- **Snapping & Tiling:** Expanded keyboard-driven window snapping covers layouts (halves, quadrants, thirds, two-thirds, center, almost maximize, maximize, restore, display move). Native macOS owns default drag-to-edge tiling. MacMiter custom edge snapping is an opt-in experiment; saved choices are preserved. Coexistence and rollback need manual hardware coverage.
- **Menu-bar management:** Declutter is in release scope; verify collapse/expand, hotkeys, auto-hide, and disable/rollback on a real Mac, including a notched display where available.
- **Roadmap features:** Scoped Find Window ([R04](manual-tests/R04-scoped-switching.md)), keyboard-first zones ([R05](manual-tests/R05-keyboard-zones.md)), and clipboard privacy controls ([R06](manual-tests/R06-clipboard-privacy.md)) are implemented with automated coverage. Real Mac acceptance remains **BLOCKED_MANUAL**.
- **Workspace and tiling:** display-aware restore previews a normalized layout and lets users remap missing displays explicitly. One-shot tiling arranges two to four selected windows with guarded session undo. [R03](manual-tests/R03-display-aware-restore.md) and [R08](manual-tests/R08-one-shot-tiling.md) remain **BLOCKED_MANUAL**.
- **Settings backup:** versioned local export of shortcut overrides, snap geometry and templates. Import stages until next launch with a local rollback journal. [R07](manual-tests/R07-settings-backup.md) remains **BLOCKED_MANUAL**.
- **Snap Assist:** explicit Quick Snap commands place the first window in a literal half; a same-display chooser offers the other half. Cancel leaves the first window snapped, and Restore keeps the existing pre-snap semantics. [R02](manual-tests/R02-snap-assist.md) remains **BLOCKED_MANUAL**.
- **Window Shelf:** optional menu panel for local app pins and individual open windows. Pinned launches do not require Accessibility; Open Windows does. No Dock modification or persistent taskbar. [R09](manual-tests/R09-window-shelf.md) remains **BLOCKED_MANUAL**.
- **Find Window:** menu-driven text search by app/title; no additional global shortcut or Screen Recording requirement. On-device keyboard/focus and coexistence acceptance: [R01](manual-tests/R01-find-window.md), **BLOCKED_MANUAL**.
- **Switcher navigation:** In Native Mac+, the switcher's arrow-key selection is skipped while snapping uses the same chords (`docs/profiles.md`).
- **Screen Recording restart:** Granting Screen Recording permission in System Settings requires restarting MacMiter for window preview thumbnails to activate, due to `CGPreflightScreenCaptureAccess()` process-level caching by macOS.
- **Clipboard History persistence:** Disk persistence is off by default. Users can opt in to local JSON at `~/Library/Application Support/MacMiter/clipboard-history.json`; an existing explicit preference is respected. Clear All Including Pins removes stored history. Known sensitive/concealed pasteboard types (`org.nspasteboard.ConcealedType`, `org.nspasteboard.AutoGeneratedType`, `com.agilebits.onepassword`) are excluded, and history is capped at 512 KB.
- **Workspace Layouts persistence:** Saved window layouts persist locally to `~/Library/Application Support/MacMiter/layouts.json`. All restore actions route through `WindowActionService` and clamp to available displays.
- **Deferred stub modules:** `finderEnhancements` defaults OFF and is deferred. Mouse enhancements and quit-on-last-window behavior are not shipped.
- **Application termination:** `AppDelegate.applicationShouldTerminate` runs async teardown of modules, shortcut monitors, observers, and display listeners before replying to AppKit; no termination timeout is enforced.
- **Spaces and Full-Screen:** Behavior with full-screen apps and secondary macOS Spaces is not promised.
- **Hardware verification:** Everything that talks to the real OS (AX, hotkeys, ScreenCaptureKit, displays, sleep/wake, local event monitors) is verified by unit/integration tests with mocks until manual acceptance scripts (`AC-01` to `AC-18`) are run on-screen.
