# Manual test script: T10 Dock lock (AC-08 second clause, AC-10, AC-11)

Run on a physical Mac with an external monitor. Record date, OS build, hardware, result. Do not mark a case
passed unless every step matched. All cases are **BLOCKED_MANUAL** until run. Automated parts are listed in
`docs/dock-lock.md`.

## Setup
1. `swift run MacMiterApp`. Open Settings > Experimental. Confirm "Dock lock (experimental)" is **off**.
2. Connect an external monitor, keep the built-in display as primary. Optionally watch the log:
   `log stream --predicate 'subsystem == "org.macmiter.app" AND category == "dock"'`.

## AC-10: enable and use the Mac normally
| Step | Expected |
|---|---|
| Turn Dock lock on | Toggle stays on, no crash |
| Move the pointer around both displays and click, drag, type | Everything behaves exactly as without the app |
| Push the pointer to the Dock edge of the external display | The Dock behaves natively (it may move displays; that is the documented limitation). The pointer is never held, warped or blocked |
| Read the toggle text | It says the experiment only observes and does not move the Dock or pointer |
| Does any permission prompt appear for mouse monitoring? | Record yes/no. If the monitor receives no events, record that too |

## AC-11: switch it off
| Step | Expected |
|---|---|
| Turn the toggle off | Observation stops; native behavior unchanged |
| Turn it on, choose menu bar "Emergency Stop: Dock Lock" | Toggle shows off in Settings; relaunch the app and it is still off |
| Turn it on, then sleep and wake the Mac | After wake it is running again, exactly once |
| Turn it on, unplug the external monitor | No crash; pointer unaffected |

## Result log
| Date | OS build | Hardware | Case | Result | Evidence |
|---|---|---|---|---|---|
| | | | AC-08/10/11 | BLOCKED_MANUAL | |
