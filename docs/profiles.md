# Shortcut profiles

MacMiter ships two shortcut sets. A profile only chooses which chords trigger MacMiter's own actions. Neither profile
changes, disables or shadows a macOS system shortcut, which is why switching is reversible: turning a profile off
unregisters only the chords MacMiter itself registered.

The active profile is stored in `~/Library/Application Support/MacMiter/profile.json` (`schemaVersion`, `activeProfile`).
The tables below are written by hand to mirror `ProfileCatalog` (keep them in sync). A unit test registers every catalog chord to prove it is valid, and asserts the switcher chords and every snap chord against this document.

| Action | Native Mac+ (default) | Windows Familiar |
|---|---|---|
| Next window (switcher) | `` ⌃` `` | `⌥⇥` (Alt+Tab) |
| Previous window | `` ⌃⇧` `` | `⌥⇧⇥` |
| Snap left half | `⌃⌥←` | `⌃⌘←` |
| Snap right half | `⌃⌥→` | `⌃⌘→` |
| Snap top half | `⌃⌥↑` | `⌃⌘T` |
| Snap bottom half | `⌃⌥↓` | `⌃⌘B` |
| Snap top left | `⌃⌥U` | `⌃⌘U` |
| Snap top right | `⌃⌥I` | `⌃⌘I` |
| Snap bottom left | `⌃⌥J` | `⌃⌘J` |
| Snap bottom right | `⌃⌥K` | `⌃⌘K` |
| Snap left third | `⌃⌥1` | `⌃⌘1` |
| Snap center third | `⌃⌥2` | `⌃⌘2` |
| Snap right third | `⌃⌥3` | `⌃⌘3` |
| Snap left two thirds | `⌃⌥E` | `⌃⌘E` |
| Snap right two thirds | `⌃⌥R` | `⌃⌘R` |
| Center (3/4 width × 4/5 height) | `⌃⌥C` | `⌃⌘C` |
| Almost maximize (9/10 × 9/10) | `⌃⌥A` | `⌃⌘A` |
| Maximize | `⌃⌥↩` | `⌃⌘↑` |
| Restore previous size | `⌃⌥⌫` | `⌃⌘↓` |
| Move to next display | `⌃⌥⌘→` | `⌃⇧⌘→` |
| Move to previous display | `⌃⌥⌘←` | `⌃⇧⌘←` |
| Toggle clipboard history | `⌃⌥V` | `⌃⌘V` |

Windows Familiar already uses `⌃⌘↑`/`⌃⌘↓` for maximize/restore, so its top/bottom half use `T`/`B`. Pressing left/right
half again cycles half → two thirds → one third. The menu bar's Quick Snap submenu offers the same actions (without
needing a chord) on the frontmost window while "Window snapping" is on; it is disabled otherwise.

While the switcher is open: hold the modifier(s) of the chord, press the key to cycle forward, add `⇧` to go backward,
`⎋` cancels, and releasing the modifier(s) switches. `W` closes the selected window. With the same modifier(s) held,
`←`/`→` also move the selection, unless a snap chord already uses those keys (then the footer hides the arrows).

**Switcher shortcuts can be changed.** In Settings → Shortcuts, recording "Next window" also sets "Previous window" to the
same keys plus `⇧`, and restoring either one restores both. A switcher shortcut must include `⌃`, `⌥` or `⌘`, because
releasing those keys is what finishes a switch. A chord that another MacMiter action or macOS already uses is refused.

## Rules
- A chord is registered only while the module that owns it is on. Turning "Window switcher", "Window snapping", or
  "Clipboard history" off in Settings releases its chords.
- A chord must include `⌃`, `⌥` or `⌘`. Reserved system chords (for example `⌘⇥`, `⌘Q`, `⌘Space`) are rejected.
- If a chord is rejected (reserved, used by another MacMiter shortcut, or refused by macOS or another app), it is not
  installed and Settings shows the reason next to it. The other chords keep working.
- In Native Mac+ the switcher's `⌃⌥←`/`⌃⌥→` selection keys are also the snap chords, so while the snapping module is on
  the arrow keys are not available inside the switcher. `⇥`/`⇧⇥` and `⎋` always work. `⌃⌥W` (close) is not a snap
  chord. The new `↑`/`↓` and `⌘`/`⇧` display chords do not overlap the switcher's session keys.
- Every chord in a profile is unique. The two profiles share no chord, and their switcher chords differ (⌃` and ⌥⇥).
  `⌃⌘Q` and `⌃⌘Space` are reserved and unused;
  `⌃⌘D` and `⌃⌘F` (Look Up, Full Screen) were deliberately avoided.

## Not verified on real hardware
Whether macOS or common apps already use these chords on a given machine, and whether `⌥⇥` or `⌃⌘` + arrows collide
with an app's own shortcuts, is checked at runtime (the chord is refused and Settings says so) and in the manual script
`docs/manual-tests/T09-profiles.md`. Each action's chord can be recorded in Settings → Shortcuts and restored to its
default; the switcher's next and previous chords are always changed and restored together.
