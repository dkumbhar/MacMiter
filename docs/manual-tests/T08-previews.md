# Manual test script: T08 previews (AC-09)

Run on a physical Mac. Record date, OS build, hardware, result (pass/fail/blocked) and a screenshot reference that
does not show private content. Do not mark a case passed unless every step matched.

Status of every case below: **BLOCKED_MANUAL** until run. Automated coverage (`CaptureFallbackTests`,
`WindowMatcherTests`, `ThumbnailSizingTests`) uses a fake capture backend; it does **not** prove anything about
ScreenCaptureKit, real thumbnails or the Screen Recording permission.

## Setup
1. `swift build`, run `MacMiterApp`, and make sure Accessibility is allowed (previews need the window list).
2. In System Settings > Privacy & Security > Screen Recording, remove MacMiter (or never allow it).
3. Open three windows of at least two apps, one of them with distinctive content, plus one minimized window.
4. The thumbnails are shown by the window switcher (T07). Open it with the shortcut of the active profile.

## AC-09: deny, then grant
| Step | Expected |
|---|---|
| With Screen Recording **not** allowed, open the switcher and move through the windows | Each card shows the app icon and window title. No thumbnails. **No system permission prompt appears by itself** |
| In Settings, click "Request Access" for Screen Recording and allow it (a restart of the app may be required by macOS) | Permission row shows "Allowed" |
| Open the switcher again and select a window | A thumbnail of that window appears within about a second, replacing the icon |
| Select the minimized window | Icon and title only (minimized windows cannot be captured) |
| Revoke Screen Recording in System Settings while the app runs, open the switcher | Fallback cards again, no crash |
| Turn "Window previews" off in Settings, open the switcher | Fallback cards, even with the permission allowed |

## Matching risk to check
There is no public API that maps an Accessibility window to a ScreenCaptureKit window (T00). The match uses owner pid
and frame, with the title as tie-breaker.
| Step | Expected |
|---|---|
| Open two windows of the same app at exactly the same position and size, select each in the switcher | Record whether each shows its own content. A swap is a **known limitation**, not a crash |
| Compare `SCWindow.frame` with the window frame in the registry on a second display | Record whether the coordinate spaces agree. If they do not, thumbnails will always fall back (safe but useless) and the matcher needs a conversion |

## Privacy checks
| Step | Expected |
|---|---|
| `log stream --predicate 'subsystem CONTAINS "MacMiter"'` while using previews | No window titles and no image data in the log |
| Check `~/Library/Application Support/MacMiter` and the temp directory | No screenshot files |
