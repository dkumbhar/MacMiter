# Manual test script: T02 permissions (AC-01, AC-02, AC-03, AC-09 part)

Run on the physical target Mac. Record date, OS build, hardware, result (pass/fail/blocked) and a screenshot reference
that does not show private content. Do not mark a case passed unless every step matched.

## Important: which process gets the permission
`swift run MacMiterApp` starts an unsigned command-line binary. macOS may attribute Accessibility and Screen Recording
to the **responsible parent process** (for example Terminal or your IDE), not to `MacMiterApp`. If the Settings window
does not change after you allow `MacMiterApp`, allow the parent app instead and note which one you used. A signed
`.app` bundle (T11) removes this ambiguity. Results here are therefore **provisional** until re-run on the bundle.

## Setup
1. `swift build` then `swift run MacMiterApp`. A menu bar icon appears, with no Dock icon.
2. Menu bar icon > Settings… (or Cmd+,).
3. In System Settings > Privacy & Security, make sure the app (or its parent) is **removed** from Accessibility and
   Screen Recording to start from "never granted".

## macOS 27.3 and later: Accessibility moved
On macOS 27.3, macOS no longer adds MacMiter to a list when it asks for window control, and there is no switch to turn
on. The permission MacMiter checks (`AXIsProcessTrustedWithOptions`) is granted under **Privacy & Security › System &
App Protection Override**. The **Accessibility** list there is now only for assistive technology and cannot be added to.
On 27.0–27.2 the same list is called **Device Control and Data Access** and still has a switch.

| Step (macOS 27.3) | Expected |
|---|---|
| With MacMiter not allowed, open its Permissions tab | The Accessibility card shows **Add MacMiter…**, five numbered steps, a note about **Choose Apps**, and a collapsed **What MacMiter uses this for** list |
| Click **Add MacMiter…** | System Settings opens on Privacy & Security. Record which list opened (System & App Protection Override, or the top level) |
| Click + below the list | A menu shows **Choose App…** and, under **Recently Requested**, MacMiter.app |
| Choose MacMiter.app | Sheet "Choose Apps for "MacMiter.app" to Control" with **Override System Protections**, **Cancel** and **Choose Apps** |
| Click **Override System Protections** | Red sheet "Your Mac will not be able to protect your data from "MacMiter.app"" with five sections, each with **OK**. **Allow System & App Protection Override** stays disabled until all five are confirmed |
| Click **OK** on all five, then **Allow System & App Protection Override**, and authenticate | MacMiter is listed. Within about 1 second its card changes to "Access Granted" without restarting |
| Use MacMiter to snap or switch a window | A blue Live Activity pill (or a status icon) shows in the menu bar while MacMiter controls windows |
| Remove MacMiter from the list with − | Within about 1 second the card returns to "Permission Required" and features that need it stop |
| Expand **What MacMiter uses this for** with VoiceOver on | Each item is read in order; each numbered step is read as "Step N of 5" |

macOS shows the same five warnings for every app; MacMiter cannot narrow them. The card lists what MacMiter actually
uses so the user can compare. Choosing **Choose Apps** instead limits control to the listed apps. Record whether MacMiter
reports "Access Granted" in that mode and which actions work; window actions on apps that were not chosen are expected
to fail.

## AC-01: deny Accessibility, app still works
| Step | Expected |
|---|---|
| Open Settings with Accessibility not allowed | Permissions section shows Accessibility "Not allowed" with the purpose text and two buttons |
| Click "Request Access", then **Don't Allow** / close the prompt | App stays responsive, no crash |
| Observe module toggles | All modules are disabled and read "Not included in this version yet." (no feature modules exist until T04+). The Settings window itself works |
| Press Tab / use VoiceOver (Cmd+F5) over the permission row | Row reads "Accessibility permission, Not allowed"; buttons are reachable by keyboard |

Result recorded as: BLOCKED_MANUAL until run. Module-level gating text ("Accessibility access is required…") cannot be
seen in the UI until a real module exists; it is covered by the automated test `AC01_deniedAccessibilityGatesFeatureWithExplanation`.

## AC-02: grant Accessibility, return to the app
| Step | Expected |
|---|---|
| Click "Open System Settings" | System Settings opens on the Accessibility pane (on macOS 27.3, Privacy & Security; see above) |
| Enable the app (or its parent) and return to MacMiter | Within about 1 second the row changes to "Allowed" and the buttons disappear, without restarting |
| Window enumeration | Not testable until T04 (WindowRegistry). Leave BLOCKED |

## AC-03: revoke Accessibility while running
| Step | Expected |
|---|---|
| With Accessibility allowed and Settings open, switch it off in System Settings | No crash. Within about 1 second the row returns to "Not allowed" with recovery buttons |
| Switch it on again | Row returns to "Allowed" without restarting |
| Gated modules stopping | Not testable until a real module exists. Covered by `AC03_revokingWhileRunningStopsHookAndExplains` with a test double |

## Screen Recording (supports AC-09, completed in T08)
| Step | Expected |
|---|---|
| Click "Request Access" on Screen Recording, then deny | Row stays "Not allowed", text says it is optional, no crash |
| Allow it in System Settings and return | Row becomes "Allowed". macOS may require restarting the app for capture to work; note whether it did |
