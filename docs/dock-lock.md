# Dock lock experiment (T10, F07)

Status: **experimental, off by default, observation only.** It does not keep the Dock on a preferred display
in this version. That is a documented limitation, not a bug (AGENTS.md: unsupported native Dock behavior is
documented, not hacked around).

## What it does
When enabled in Settings > Experimental, it watches the pointer with a passive `NSEvent` global monitor.
When the pointer reaches the Dock edge of a display that is **not** the primary (preferred) display, it counts
the contact and calls the intervention hook. The only shipped hook, `ReportOnlyIntervention`, does nothing.
So no pointer, Dock or window is ever moved, confined or blocked.

The preferred display is the primary display. There is no per-display preference yet, because that would add
a new field to `settings.json`.

## Why there is no real intervention
No public API was verified that would hold the native Dock on one display without interfering with the pointer.
MacMiter does not move or trap the pointer and does not add an event tap or Input Monitoring requirement.

## Safety design (already in place for a future hardware-proven intervention)
| Requirement | Mechanism | Test |
|---|---|---|
| Feature flag, off by default | Normal module toggle; `dockLock` is never in the default enabled set | `dockLockIsOffUnlessTheUserTurnsItOn`, `defaultsKeepDockLockOff` |
| Input only observed | `PointerObserving` has no way to modify or swallow events; no event tap exists | `SourcePolicyTests.noEventTapAndNoPointerManipulation` |
| Rollback | `DockLockIntervening.disengage()` runs on stop, kill switch, display change, sleep, trip and when the pointer leaves the edge | `AC11_stopRollsBackAndReleasesTheObserver`, `AC08_aDisplayChangeRollsBackAndUsesTheNewTopology`, `sleepStopsTheExperimentLikeAnyOtherModule` |
| Kill switch | Menu bar item "Emergency Stop: Dock Lock" calls `DockLockService.killSwitch()`: rollback, stop, then the trip handler switches the feature off and persists it | `AC11_killSwitchRollsBackStopsAndReportsOnce`, `AC11_killSwitchThroughTheManagerSwitchesTheFeatureOffAndPersistsIt` |
| Watchdog: stall | A task independent of the service actor calls `disengage()` and stops the observer directly if pointer events sit unprocessed for more than 1 s, then the service reports a trip | `watchdogRollsBackWithoutTheServiceWhenItStalls` |
| Watchdog: held too long | An intervention held for more than 5 s is released; it is not re-applied until the pointer leaves the edge | `watchdogReleasesAnInterventionHeldTooLongAndWaitsForThePointerToLeave` |
| No backlog | Pointer events go through a newest-only buffer of one | by construction |

Intervention contract (documented on `DockLockIntervening`): never move, warp, confine or consume input;
`engage` returns immediately; `disengage` is idempotent, undoes everything and is callable from any thread.

## Known limits
- The Dock edge is inferred from the gap between a display's frame and visible frame. With an auto-hidden Dock
  there is no gap, so it assumes the bottom edge.
- Whether macOS delivers global mouse-moved events to an `NSEvent` monitor without any permission is
  unverified. If it needs one, the module simply sees no events. See `docs/manual-tests/T10-dock-lock.md`.
- The module still lists Accessibility as its required permission (the shared default for every module), which
  the mouse monitor itself may not need. Harmless, but not tuned.
- Watchdog and strip thresholds (1 s, 5 s, 2 pt) are starting values, not measured.
