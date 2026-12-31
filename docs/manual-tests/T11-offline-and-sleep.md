# Manual test script: T11 sleep/wake and offline (AC-16, AC-18) and idle footprint

Run on a physical Mac with Accessibility granted to the app. Record date, OS build, hardware, result. Do not
mark a case passed unless every step matched. All cases are **BLOCKED_MANUAL** until run.

## Setup
1. `swift run MacMiterApp` (or the release build). Grant Accessibility. Enable switcher, snapping, previews.
2. Optional: connect an external monitor. Watch the log:
   `log stream --predicate 'subsystem == "org.macmiter.app" AND category == "modules"'`.

## AC-16: sleep and wake
| Step | Expected |
|---|---|
| Use the switcher chord and one snap chord | Both work |
| Sleep the Mac and wake it. The log shows "System will sleep" then "System woke" | No crash |
| Use the switcher chord and the snap chord again | Each acts once per press, not twice (no duplicate hooks) |
| Repeat the sleep/wake cycle 5 times | Same result; CPU and memory in Activity Monitor do not grow cycle over cycle |
| Change the monitor setup (unplug or plug) while asleep, then wake | Windows snap onto the displays that exist now |
| Revoke Accessibility in System Settings while asleep, then wake | Settings shows Accessibility not allowed; no chord fires; no crash |
| Turn a module off, sleep, wake | It stays off |

## AC-18: offline
| Step | Expected |
|---|---|
| Turn Wi-Fi off and unplug Ethernet (or use Airplane mode) | |
| Launch the app, then use switcher, snapping, previews (with Screen Recording allowed), profile switching and settings toggles | Everything works as online. No error, no spinner, no "offline" message |
| In Terminal: `lsof -a -i -p $(pgrep MacMiterApp)` | No output (no internet sockets) |
| Optional: `nettop -p $(pgrep MacMiterApp) -L 1` | No bytes in or out |

## Idle footprint (TEST_PLAN targets: CPU < 1 %, memory < 150 MB with core modules enabled)
Record `ps -o %cpu,rss -p $(pgrep MacMiterApp)` after 60 s idle, and again with 20+ windows open.

## Result log
| Date | OS build | Hardware | Case | Result | Evidence |
|---|---|---|---|---|---|
| | | | AC-16 | BLOCKED_MANUAL | |
| | | | AC-18 | BLOCKED_MANUAL | |
