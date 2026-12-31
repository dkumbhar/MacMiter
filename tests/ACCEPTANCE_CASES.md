# Executable acceptance-case specifications

Each case must have a matching automated test name `ACxx_*` where feasible and a manual evidence entry where OS interaction is required. Record date, OS build, Mac hardware, test steps, expected/actual result, screenshot/log reference (without sensitive content), and pass/fail/blocked.

| ID | Steps | Expected result | Primary execution |
|---|---|---|---|
| AC-01 | Fresh install, deny AX; open settings | App works; gated controls explain permission | UI/manual |
| AC-02 | Grant AX in System Settings, return to app | Capabilities update and eligible windows enumerate | Mac/manual |
| AC-03 | Revoke AX while app runs | No crash; gated features disable and explain recovery | Mac/manual |
| AC-04 | Open three eligible windows, invoke switcher, choose one | Selected individual window gains focus | Mac/manual + registry unit |
| AC-05 | Invoke switcher, navigate, cancel | Original focus remains, no action taken | Mac/manual + state unit |
| AC-06 | Snap window left, quadrant, maximize, restore | Frame within visible display bounds and prior frame restored | Mac/manual + geometry unit |
| AC-07 | Snap on external monitor then unplug it | No stuck operation; recoverable window position | Mac/manual + topology unit |
| AC-08 | Reconnect monitor and change primary display | Registry updates; Dock module remains safe | Mac/manual |
| AC-09 | Deny capture, open preview; then grant | Title/icon fallback on denial; thumbnails only after consent | Mac/manual + capability unit |
| AC-10 | Enable Dock lock experiment, attempt normal pointer/Dock actions | Input remains usable; unsupported behavior clearly reported | Mac/manual, gated |
| AC-11 | Disable Dock lock / force kill switch | Interception stops and native Dock operation resumes | Mac/manual, gated |
| AC-12 | Apply Windows Familiar profile | Documented shortcuts activate without duplicates | Mac/manual + profile unit |
| AC-13 | Switch back to Native Mac+ | Overrides unregister and native bindings preserved | Mac/manual + profile unit |
| AC-14 | Configure duplicate/reserved shortcut | Conflict shown, invalid binding not installed | Unit + UI |
| AC-15 | Terminate app with tracked windows | Stale windows removed, no crash | Mac/manual + registry unit |
| AC-16 | Sleep/wake with modules enabled | Services recover without duplicated taps | Mac/manual |
| AC-17 | Disable each module, restart app | Its hooks stop; settings persist and no orphan listeners | Integration/manual |
| AC-18 | Disconnect network, use all MVP core features | Core operations function; no required cloud requests | Mac/manual |

## Minimum automated suite to implement
`CapabilityRegistryTests` (permissions/version/feature flag), `SnapGeometryTests` (scales/insets/negative origins), `WindowRegistryTests` (stale PID/AX failures), `SwitcherStateTests` (cycle/reverse/cancel), `ShortcutConflictTests`, `ProfileMigrationTests`, `DisplayTopologyTests`, `ModuleLifecycleTests`, `CaptureFallbackTests`, `DockLockKillSwitchTests`. Do not claim these exist until code is generated.

## Release roadmap additions

- **R01 — Find Window:** Open from the menu, search by app/title, navigate and focus one window with Return; Escape cancels. Search does not require Screen Recording or change hold-to-cycle shortcuts. Cover stale windows, Accessibility grant/revocation, module disable, sleep/wake, multiple displays, VoiceOver and light/dark appearance. See [manual procedure](../docs/manual-tests/R01-find-window.md). On-device result: **BLOCKED_MANUAL**.
- **R04 — Scoped Switching:** Find Window supports All Windows, Current App and Focused Display; app exclusions persist locally without changing cycle shortcuts. Verify scope anchoring, two displays, empty/unavailable scope behavior, accessibility, and removal. See [manual procedure](../docs/manual-tests/R04-scoped-switching.md). On-device result: **BLOCKED_MANUAL**.
- **R06 — Clipboard Privacy:** Verify pause/expiry/resume, ignore-next and own-copy behavior, retention for unpinned clips, clear confirmations, and deletion failure/retry. See [manual procedure](../docs/manual-tests/R06-clipboard-privacy.md). On-device result: **BLOCKED_MANUAL**.
- **R05 — Keyboard Zones:** Place the focused window into a preset or custom zone using digit/navigation or click, without custom drag snapping. Verify stale-target refusal, display containment, unavailable layout fallback, and accessibility. See [manual procedure](../docs/manual-tests/R05-keyboard-zones.md). On-device result: **BLOCKED_MANUAL**.
- **R09 — Window Shelf:** Opt in, pin/reorder/launch local apps, focus a specific open window, and confirm pins remain usable with Accessibility denied. Verify lifecycle, permissions, keyboard/VoiceOver and system Dock coexistence. See [manual procedure](../docs/manual-tests/R09-window-shelf.md). On-device result: **BLOCKED_MANUAL**.
- **R10 — Performance, hardening and VoiceOver:** Check Find Window, switcher and edge-drag responsiveness with many windows; behaviour with a hung app; set-aside backups for corrupt settings files; clamped menu bar auto-hide values; Finder partial failures; save-failure messages; and VoiceOver labels in Settings, Clipboard History and the menu bar separator. See [manual procedure](../docs/manual-tests/R10-performance-and-accessibility.md). On-device result: **BLOCKED_MANUAL**.
- **R11 — Menu Bar Declutter:** On macOS 27 and later, confirm MacMiter adds no separator or chevron and the Settings card explains the built-in controls (Allow in the Menu Bar, ⌘-drag, the « overflow button). On macOS 26 and earlier, confirm the separator hides and shows icons. See [manual procedure](../docs/manual-tests/R11-menu-bar-declutter.md). On-device result: **BLOCKED_MANUAL**.
- **R02 — Snap Assist:** An explicit left/right Assist command places the first window in the literal half and offers another same-display window for the free half. Confirm cancellation, Restore, ordinary cycling, stale-window/display refusal, and no Screen Recording requirement. See [manual procedure](../docs/manual-tests/R02-snap-assist.md). On-device result: **BLOCKED_MANUAL**.
- **R08 — One-Shot Tiling:** Preview and tile two to four eligible windows, then safely undo only unchanged surviving placements. See [manual procedure](../docs/manual-tests/R08-one-shot-tiling.md). On-device result: **BLOCKED_MANUAL**.
- **R03 — Display-Aware Restore:** Preview display and window matches, explicitly map unavailable displays, apply verified placements, and preserve legacy layout data. See [manual procedure](../docs/manual-tests/R03-display-aware-restore.md). On-device result: **BLOCKED_MANUAL**.
- **R07 — Settings Backup:** Preview and stage selected portable sections, apply on next launch, reject invalid/conflicting inputs, verify recovery and redaction, and restore the preceding settings without overwriting later edits. See [manual procedure](../docs/manual-tests/R07-settings-backup.md). On-device result: **BLOCKED_MANUAL**.
