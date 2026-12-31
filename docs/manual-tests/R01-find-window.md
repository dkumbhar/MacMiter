# R01 — Find Window on a real Mac

**Status:** `BLOCKED_MANUAL` until run on a local packaged build with the user's permission. **Owner:** release tester. This is separate from existing AC-04/AC-05 cycling tests. The build and mock tests do not establish focus, TCC, or VoiceOver behavior.

Record the Mac model, macOS/Xcode, build and commit or working-tree snapshot, display arrangement, active profile, and actual outcome for each case. Do not include window titles or screenshots containing private data in shared evidence; use throwaway documents named for the test.

| Case | Steps | Expected |
|---|---|---|
| Search and focus | Open two throwaway windows in one app and one in another. From the menu bar choose **Find Window…**, type part of an app name and a title, move with ↑/↓, press Return. Repeat by clicking a result. | Text enters the picker, not the previous app; rows filter; exactly the chosen window gains focus. ok find No Screen Recording prompt. |
| Cancel and click-away | Open the picker from an external app, type a query, press Escape. Repeat, then click a different app instead. | Escape closes the picker and returns to the previous app if it still exists; clicking another app closes without stealing that app's focus. Reopen: previous query is gone. |
| Window churn | While the picker is open, close one matching window from another process or scripted test fixture controlled by the tester, then try again with a minimized window. | Results update; no attempt is applied to a closed window. A supported minimized window can be raised. |
| Coexistence | Trigger the ordinary window-cycle shortcut while Find Window is open. Repeat with Clipboard History. Verify normal cycling/cancel separately in both profiles. | Only the intended picker remains active; no Find Window key intercepts in other apps or panels. Normal cycle shortcuts and modifier-release commit are unchanged. |
| Authorization and lifecycle | Try without Accessibility; grant and retry with Screen Recording denied. While a picker is open, revoke Accessibility, then repeat with module disable and sleep/wake. | Menu entry is unavailable before Accessibility; with Accessibility only, titles and icons suffice. Revocation, disable and sleep dismiss; wake/re-enable do not reopen the picker. |
| Usability | Try keyboard only, VoiceOver, light/dark mode and a secondary display. | Search field is labeled; selection and result names are discoverable; panel fits visible screen on each display. |
