# Manual test script: T03 displays (AC-07, AC-08)

Run on a physical Mac with at least one external monitor. Record date, OS build, hardware, result (pass/fail/blocked)
and a screenshot reference that does not show private content. Do not mark a case passed unless every step matched.

Status of every case below: **BLOCKED_MANUAL** until run. The automated parts (topology diff, coordinate flip,
best-display and nearest-display fallback, registry events) are covered by `DisplayTopologyTests` and
`DisplayRegistryTests`; only one internal display was available when they ran.

## Setup
1. `swift build`, then run the app (`swift run MacMiterApp`). Connect an external monitor.
2. Note the arrangement in System Settings > Displays (which display is primary, relative positions).
3. The T03 `DisplayRegistry` has no UI. Observe it through the unified log:
   `log stream --predicate 'subsystem CONTAINS "MacMiter"'`.
   If the registry is not yet started by the app at this commit, mark the case BLOCKED_MANUAL and record why.

## AC-07 (display part): unplug a monitor
| Step | Expected |
|---|---|
| Unplug the external monitor while the app runs | Registry reports one removed display; no crash, no hang |
| Check the remaining display list | Exactly one display, marked primary, with a positive size |

Window recovery after unplug (snapped window clamped onto the remaining display) belongs to T05 and is checked there.

## AC-08: reconnect and change primary
| Step | Expected |
|---|---|
| Reconnect the external monitor | Registry reports one added display with the same `DisplayID` as before |
| Make the external monitor primary (System Settings > Displays > drag the menu bar) | Registry reports a primary change; exactly one primary |
| Place a display to the left of or below the primary (negative origin) | Frames use top-left-origin global coordinates; the left/below display has a negative x or y per the AX space |

## Not covered by this script
- Sleep/wake and display-change timing (AC-16, T11).
- Dock behavior (AC-08 second clause, T10, flagged off).

## Result log
| Date | OS build | Hardware | Case | Result | Evidence |
|---|---|---|---|---|---|
| | | | | BLOCKED_MANUAL | |
