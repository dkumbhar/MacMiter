# Foreground dialogs — on-device regression

**Status:** `BLOCKED_MANUAL` · **Owner:** release tester. The source-wiring tests and build do not prove macOS window stacking, Space behavior, or keyboard focus. Use a packaged test copy and throwaway windows or clipboard entries.

| Surface | Start with a different app in front | Expected |
|---|---|---|
| Find Window | Open from the MacMiter menu, then type without clicking the panel. | Picker appears above the foreground app and accepts text. Return focuses the selection; Escape or click-away dismisses. |
| Clipboard History | Open from the MacMiter menu and once by shortcut. Navigate and use Escape; open the clear confirmation without actually deleting test data. | Picker appears above the app; keys work only in the picker, and the confirmation stays visible until canceled. |
| Window Shelf | Open the shelf, invoke **Pin App…**, then cancel. | Shelf and attached native chooser are visible above the foreground app; cancel returns to the shelf. |
| Quick Snap | Open **Place in Zone…**, **Tile Open Windows…**, **Undo Last Tiling…**, and **Left Half + Assist…** with eligible test windows. Try again with no focused eligible window. | Each picker or explanatory alert is visible on its target display and responds to keyboard/click input; no duplicate picker remains. |
| Settings and sheets | Open Settings, then the workspace preview, backup import/export, Find Window exclusions, and clipboard clear confirmation. | The requested Settings window and its child dialog are visible together; dismissing a child leaves Settings in place. Unrelated pickers do not come forward. |
| Passive overlays | Use the hold-to-cycle switcher and, if already enabled, the optional snap outline. | Overlays do not become key; existing shortcut and modifier behavior is unchanged. |

Repeat on a secondary display and with a full-screen foreground app where available. If a dialog still lands behind another window, record which surface, monitor, and whether full-screen or Stage Manager was active. Do not include private window titles in shared evidence.
