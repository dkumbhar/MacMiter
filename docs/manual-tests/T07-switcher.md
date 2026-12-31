# Manual test script: T07 window switcher (AC-04, AC-05, parts of AC-15)

Run on a physical Mac with Accessibility allowed. Record date, OS build, hardware, result (pass/fail/blocked) and a
screenshot reference that does not show private content. Do not mark a case passed unless every step matched.

Status of every case below: **BLOCKED_MANUAL** until run. Automated coverage (`SwitcherStateTests`,
`SwitcherControllerTests`) drives the real `ShortcutService`, `InputEventService`, `WindowRegistry` and
`WindowActionService` with fake OS adapters. It does **not** prove that the panel appears, that the hotkeys fire, or
that real apps take focus.

The switcher panel and the real hotkey/modifier adapters are wired in the app at T09 (profiles). Until that commit,
these steps cannot be run end to end; mark BLOCKED_MANUAL and say so.

## Setup
1. `swift build`, run `MacMiterApp`, allow Accessibility, make sure "Window switcher" is on in Settings.
2. Open three windows: two of one app (for example two Finder windows) and one of another app.
3. Chords (Native Mac+): next `` ⌃` ``, previous `` ⌃⇧` ``, cancel `⎋` while open. Windows Familiar: `⌥⇥` / `⌥⇧⇥`.

## AC-04: choose an individual window
| Step | Expected |
|---|---|
| Hold the modifier(s), press Tab once | Panel appears centered on the display with the mouse; the second most recent window is highlighted; the frontmost app keeps keyboard focus |
| Press Tab again while holding | Highlight moves to the next card; wraps after the last |
| Press Shift+Tab | Highlight moves back |
| Release the modifier(s) | Panel disappears; the highlighted **window** (not just its app) is frontmost and focused |
| Two windows of one app are both listed as separate cards | Yes: individual windows, not apps |
| Tap the chord quickly without holding | Switches to the previous window |

## AC-05: cancel
| Step | Expected |
|---|---|
| Open the switcher, move the highlight, press Esc | Panel disappears, the window that had focus before still has focus, no window changed |
| Release the modifiers after Esc | Nothing happens |

## Keys and edge cases
| Step | Expected |
|---|---|
| While open press `←`/`→` with the modifiers held (Windows Familiar) | Highlight moves. In Native Mac+ these arrows are also the snap chords, so they are skipped: Tab navigation still works (record this) |
| Close the highlighted window from another route while the switcher is open (hard to do; or quit its app) | Card disappears, highlight stays valid, no crash |
| Only one window exists | Panel shows one card; releasing focuses it, no error |
| No eligible windows (quit everything) | Nothing appears and nothing breaks |
| Minimized window selected, release | Window is restored and focused (record whether it is) |
| Turn "Window switcher" off in Settings | Chord does nothing; `ps`/Activity Monitor shows no extra activity; no panel |

## Accessibility
| Step | Expected |
|---|---|
| VoiceOver on, open the switcher, press Tab | VoiceOver announces the selected card ("title, app name") on each move. Record whether the announcement is heard, since the panel never becomes key |
| Increase contrast / reduce transparency in System Settings > Accessibility > Display | Panel remains readable; selection is visible without color alone (outline) |
| Light and dark appearance | Both legible |

## AC-15 (switcher part)
| Step | Expected |
|---|---|
| Open the switcher, quit one listed app from the Dock | Its cards disappear from the open switcher, no crash |
