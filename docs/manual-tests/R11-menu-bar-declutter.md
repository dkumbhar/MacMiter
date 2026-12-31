# R11 — Menu Bar Declutter on a real Mac

**Status:** `BLOCKED_MANUAL` until run on a local packaged build. **Owner:** release tester. Automated tests use a mock presenter. They do not show what the menu bar draws.

Record the Mac model, macOS version and build, display arrangement (and whether it has a notch), number of menu bar icons, and the actual outcome for each case.

## macOS 27 and later: built-in controls

macOS 27 rebuilt the menu bar. A status item wider than about half the display is dropped from the bar instead of laid out, so MacMiter's widening separator cannot hide anything. macOS 27 has its own « overflow button (VoiceOver name **Show Hidden Menu Bar Items**) and a per-app **Allow in the Menu Bar** setting. On macOS 27, MacMiter adds nothing to the menu bar for this feature.

| Case | Steps | Expected |
|---|---|---|
| No duplicate controls | With Menu Bar Declutter on, look at the menu bar. | No MacMiter `|` separator and no ‹ / › chevron. The only overflow control is macOS's « when icons don't fit. |
| Settings card | Open Settings → General and the Menu Bar Declutter card. | It says macOS 27 has built-in controls and lists three numbered steps. There is no auto-collapse slider or Expand button. |
| Open Menu Bar Settings | Click **Open Menu Bar Settings…**. | System Settings opens. Record whether it lands on **Menu Bar** or another pane. |
| Hide an app's icon | In System Settings → Menu Bar → Allow in the Menu Bar, turn one throwaway app off. | Its icon leaves the menu bar. Turning it back on restores it. |
| Overflow | Open enough menu bar apps that icons don't fit. | macOS shows «. Clicking it shows the hidden icons; you cannot choose which icons go there. |
| Shortcut | Press the Menu Bar Declutter shortcut (⌃⌥B Native, ⌃⌘\ Windows Familiar). | Nothing changes in the menu bar and nothing breaks. |
| Turn the module off and on | Toggle Menu Bar Declutter in Settings. | No MacMiter menu bar item appears or disappears for this feature. |

## macOS 26 and earlier: MacMiter separator

| Case | Steps | Expected |
|---|---|---|
| Separator and chevron | With Menu Bar Declutter on, look at the menu bar. | A `|` separator and a ‹ / › chevron appear. |
| Arrange | Expand, hold ⌘ and drag an icon to the left of `|`, then collapse. | The icon is hidden when collapsed and shown when expanded. |
| Auto-collapse | Set the delay to 5 s, expand, wait. | The section collapses after about 5 seconds. |
| VoiceOver | Move VoiceOver to the separator. | It reads "Menu bar separator" with help text about ⌘-dragging. |
