# Security review (T11)

Scope: the app’s public API use, permissions, local data handling, and network behavior. This is a project self-review based on source inspection, `SourcePolicyTests`, and an offline launch check, **not** an independent audit or a verification of every macOS configuration. Independent review and on-device sign-off are still required before a [public binary release](RELEASE.md).

## Findings
| Area | Result | Evidence |
|---|---|---|
| Network | **None.** No networking API, URL literal, updater, telemetry or crash reporter in the sources. The app has no listening port and no client sockets. | `AC18_noNetworkingAPIsAreUsed`; `lsof -a -i` on a launched release build showed no internet sockets during an offline launch check |
| Dependencies | **None.** `Package.swift` declares no packages, so there is nothing to scan, pin or patch. | `AC18_packageHasNoThirdPartyDependencies` |
| Private APIs | None (`_AXUIElement*`, CGS, SLS, SkyLight, `dlsym`, `@_silgen_name`). | `noPrivateAPIsOrRuntimeSymbolLookup` |
| Code execution | No `Process`, shell, AppleScript, `system`, `popen`. | `noShellOrScriptExecution` |
| Input interception | No `CGEventTap`, so no Input Monitoring permission. Global hotkeys use Carbon `RegisterEventHotKey` (OS-delivered, cannot read arbitrary keys). Shortcut recorder uses local `NSEvent.addLocalMonitorForEvents(matching: .keyDown)` active **only** while recording a single row in Settings. Clipboard panel keyboard navigation uses local `NSEvent` key monitoring active **only** while the panel is visible. Modifier and pointer observation use passive `NSEvent` monitors. Nothing posts or warps input. | `noEventTapAndNoPointerManipulation`, `ProfileTests`, `ClipboardHistoryTests` |
| Permissions | Only Accessibility and Screen Recording (as approved). Requested only from a user action. Screen Recording is never prompted by capture. Deferred stub modules (`finderEnhancements`, `mouseEnhancements`, `quitOnLastWindowClose`) are defaulted OFF and require no extra permissions. | T02, T08 tests, `CapabilityRegistryTests` |
| Data at rest | All local files in `~/Library/Application Support/MacMiter/` are written atomically with schema checks and corrupt/newer files moved to `.unreadable`: (1) `settings.json` (module toggles), (2) `profile.json` (schema v2 with active profile and custom chord overrides), (3) `clipboard-settings.json` (persistence preference), (4) `clipboard-history.json` (non-sensitive text items, excluded sensitive types, disk storage is opt-in, 512 KB cap), and (5) `layouts.json` (user-saved window layouts with bundle ID and relative frames). | `SettingsStoreTests`, `ProfileTests`, `ClipboardHistoryTests`, `WorkspaceLayoutServiceTests` |
| Data in memory | Window thumbnails live in memory only (12 entries, 24 MB, 3 s TTL), are cleared on stop and on permission loss, and are never written to disk or logged. Clipboard history holds up to 50 items / 512 KB in memory, excluding sensitive pasteboard types. | `CaptureFallbackTests`, `ClipboardHistoryTests` |
| Logging | `os.Logger` with subsystem `org.macmiter.app`, categories for feature identifiers and state transitions only. No `print`/`NSLog`. No window titles, images, clipboard text, or window frames are interpolated into log calls. | `noCrashingShortcutsOrConsoleLogging`, `logCallsDoNotInterpolateWindowContent` |
| Crash safety | No `try!`, `as!` or `fatalError` in shipped code. | `noCrashingShortcutsOrConsoleLogging` |
| Input validation | Settings, profiles, clipboard, and layout files are decoded with schema versions; unknown or newer data falls back to defaults. Shortcut chords are validated (reserved, invalid, duplicate, OS-refused). Blank layout names and whitespace-only entries are rejected. | `ProfileTests`, `ShortcutConflictTests`, `WorkspaceLayoutServiceTests` |
| Secrets | The repository excludes common credential and signing-file paths. This is not a comprehensive secret scan. | `.gitignore`, `scripts/check_public_tree.sh` |
| Containers, TLS, auth, binding | Not applicable: no server, no container, no network, no accounts. | |
| Experimental & Deferred risk | Dock lock cannot trap the pointer (observes only, kill switch, watchdog, rollback). Deferred stub modules (`finderEnhancements`, `mouseEnhancements`, `quitOnLastWindowClose`) remain defaulted OFF without active polling loops. | `docs/dock-lock.md`, `CapabilityRegistryTests` |

## Residual risks
1. **Accessibility is a powerful permission.** The app uses it to read window titles/frames and to move, raise,
   minimize and close windows. Titles are shown in the switcher and layout manager and never logged. Reviewers should
   confirm no other use.
2. **Window matching for previews is heuristic** (pid + frame + title). It can show the wrong window of the
   same app, never another app's window.
3. **Ad-hoc local signed builds only.** Packaged via `scripts/package_app.sh` with bundle ID `org.macmiter.app` and ad-hoc signature (`codesign -s -`). Developer ID signing, hardened runtime, and Apple notarization are pending credentials.
4. **Global hotkey conflicts** with other apps are reported, not resolved.
5. **Nothing here was tested on hardware by a human** beyond a launch smoke. See the manual scripts (`AC-01` to `AC-18` remain `BLOCKED_MANUAL`).

## Open items (need a human)
- Independent security review and SAST/dependency scanning in CI (the repository CI runs tests only).
- Keep the repository hygiene checks in CI, and review any future dependencies before importing them.
