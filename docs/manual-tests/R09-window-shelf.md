# R09 — On-demand Window Shelf

**On-device status:** `BLOCKED_MANUAL` · **Owner:** release tester. Use throwaway windows and apps. The automated opener is a mock; it does not verify AppKit activation, screen placement, or TCC behavior.

1. With fresh preferences, verify the shelf is absent from the MacMiter menu. Enable it in **Settings → General**, then open **Window Shelf…**. Confirm the panel appears only on request and the system Dock/menu bar remain unchanged.
2. Select **Pin App…**, choose a local app, and pin another using an open-window row. Verify no duplicate pin for two windows of the same app. Reorder with the buttons and with Option-Up/Down, remove a pin, then restart and verify the saved order and enable state. If a pinned app is no longer installed, verify launch is unavailable and the pin can be removed.
3. Use Up/Down and Return to open a pinned app or focus an exact open window. Switch between two windows of the same app to confirm focus is by window, not app. Use Tab and Space to operate individual buttons. Test VoiceOver, dark/light mode, and a second display.
4. Launch a pin with Accessibility denied, then grant/revoke Accessibility with the shelf open. Pinned apps stay available; the Open Windows list is permission-gated and must clear on revocation. Screen Recording is not necessary to use pinned apps or the window list.
5. Dismiss via Escape, click another app, disable the shelf, and sleep/wake. It must not reopen on its own. Check coexistence with full-screen apps, Stage Manager, Find Window, and the cycle switcher. The shelf does not reserve space or create an always-visible taskbar.


## Grouping, previews, and actions

6. Open several test windows in two apps. Confirm the list groups windows by app and **Show windows from** limits the list to the app you pick. Use the arrow keys and Return; focus should go to the highlighted window and not a different one in the group.
7. Select a window and choose **Show Preview**. Verify that only the selected window has a thumbnail, that a minimized window shows an explanation instead, and that changing selection promptly removes the old image. Deny or revoke Screen Recording, or disable Window Previews while the shelf is open. The thumbnail should clear; titles, icons, and window actions should still work when Accessibility remains granted. No new permission prompt should appear simply from browsing windows.
8. Use **Arrange** on a resizable test window to cycle its left or right position and move it to the next or previous display. Try a single display and then disable Window Snapping; the app should report the missing display or disable arrangement rather than targeting another window. Exercise **Close Window…** with both Cancel and confirmation, then close a window outside the shelf while it is selected. Verify no other window closes. Repeat confirmation and cancellation using keyboard controls and VoiceOver.
