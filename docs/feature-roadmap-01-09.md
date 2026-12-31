# MacMiter feature status and roadmap

All nine features below are implemented in the source preview. Automated coverage is summarized in the [verification log](verification-log.md); **on-device acceptance is still pending**. The first GitHub release contains source code only, not a signed or notarized app.

| Feature | What works in the source preview | On-device check |
|---|---|---|
| Find Window | Search app names and window titles; use keyboard or click to focus a window. | [R01](manual-tests/R01-find-window.md) |
| Snap Assist | Snap to an exact half, then choose a second window; cancel leaves the first in place. | [R02](manual-tests/R02-snap-assist.md) |
| Display-Aware Restore | Preview which windows and displays a saved layout would use; choose replacements when needed. | [R03](manual-tests/R03-display-aware-restore.md) |
| Scoped Switching | Narrow Find Window to the current app or focused display; exclude apps. | [R04](manual-tests/R04-scoped-switching.md) |
| Keyboard Zones | Place a window into a zone without enabling custom drag snapping. | [R05](manual-tests/R05-keyboard-zones.md) |
| Clipboard Privacy | Pause, skip the next observed copy, configure retention, and clear history. Disk storage is opt-in. | [R06](manual-tests/R06-clipboard-privacy.md) |
| Settings Backup | Export supported settings and preview selected changes before importing on relaunch. | [R07](manual-tests/R07-settings-backup.md) |
| One-Shot Tiling | Preview and place two to four selected windows, with guarded session undo. | [R08](manual-tests/R08-one-shot-tiling.md) |
| Window Shelf | Opt in to browse pinned apps and app-grouped windows. Show a preview on demand and focus, close, or arrange the selected window. | [R09](manual-tests/R09-window-shelf.md) |

## What’s next

1. Validate permissions, window focus, placement and undo on macOS 14 and on a Mac with external displays. Test [foreground dialogs](manual-tests/foreground-dialogs.md), [Launch at Login](manual-tests/launch-at-login.md), keyboard navigation, VoiceOver, and both shortcut profiles.
2. Fix and retest issues found in the source preview. See the [UI improvement proposals](design/UI-ROADMAP.md) for potential follow-up work, not release promises.
3. Complete the [binary release checklist](RELEASE.md), including independent review, Developer ID signing and notarization, before publishing an app download.
