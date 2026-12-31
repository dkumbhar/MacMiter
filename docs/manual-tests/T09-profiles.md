# Manual test script: T09 profiles (AC-12, AC-13, AC-14) and snapping wiring

Run on a physical Mac with Accessibility allowed. Record date, OS build, hardware, result (pass/fail/blocked) and a
screenshot reference that does not show private content. Do not mark a case passed unless every step matched.

Status of every case below: **BLOCKED_MANUAL** until run. Automated coverage (`ProfileCatalogTests`,
`ProfileMigrationTests`, `ProfileServiceTests`, `ProfileModuleTests`) uses fake hotkey, modifier and window adapters.
It proves the registration logic, not that a real key press arrives or that a real window moves.

Chord tables: `docs/profiles.md`.

## Setup
1. `swift build`, run `MacMiterApp`, allow Accessibility. Open Settings from the menu bar icon.
2. Make sure "Window switcher" and "Window snapping" are on. Open two or three ordinary app windows.

## AC-12: Windows Familiar
| Step | Expected |
|---|---|
| In Settings > Shortcut profile choose "Windows Familiar" | The list shows `⌥⇥`, `⌥⇧⇥`, `⌃⌘←` ... each marked "Active" |
| Hold `⌥` and press `⇥` | Switcher opens (as Alt+Tab would); release `⌥` focuses the window |
| `⌃⌘←`, `⌃⌘→`, `⌃⌘↑`, `⌃⌘↓` on a window | Left half, right half, maximize, restore |
| `⌃⌘U/I/J/K` | Quadrants |
| Press the old Native chord `⌃⌥←` | Nothing happens from MacMiter |
| Check each chord triggers exactly **one** action per press (no double snap, no double switcher) | Yes |

## AC-13: switch back
| Step | Expected |
|---|---|
| Choose "Native Mac+" | List shows `` ⌃` ``, `⌃⌥←` ... "Active" |
| Press the Windows chords (`⌥⇥`, `⌃⌘←`) | MacMiter does nothing. Any other app's use of those keys works again |
| Press `⌘⇥` (macOS app switcher), `⌘`` ` | Still the macOS behavior in both profiles |
| Quit and relaunch the app | The last profile is still selected |
| Delete `~/Library/Application Support/MacMiter/profile.json`, relaunch | Native Mac+ is selected, no crash |

## AC-14: conflicts
| Step | Expected |
|---|---|
| Make another app (or a macOS shortcut in System Settings > Keyboard > Keyboard Shortcuts) use one of the profile chords, then relaunch or switch profile and back | The row says "Not active: in use by macOS or another app"; the other chords still work; no crash |
| Record which default chords, if any, were already taken on this Mac | Write them in the verification log; adjust `ProfileCatalog` only through a reviewed change |
| VoiceOver on the Settings window | Each row reads "label, chord" with the status as its value; problem rows are readable without color |

## AC-17: module off means hooks off
| Step | Expected |
|---|---|
| Turn "Window snapping" off | Snap chords stop working immediately; their rows say "Module is off" |
| Turn "Window switcher" off | The switcher chord stops working; no panel appears |
| Activity Monitor: CPU of MacMiter with both off | Idle |

## Snapping (feeds AC-06 and AC-07 on real windows)
| Step | Expected |
|---|---|
| Snap a window left, then top right, then maximize, then restore | Each lands on the visible frame of its display (below the menu bar, outside the Dock); restore returns the original frame |
| Snap with a minimized-only app focused | Nothing happens, no error |
| Move a window to the external display and snap | It snaps on that display |
