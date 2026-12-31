# R04 — Scoped Switching

**On-device status:** `BLOCKED_MANUAL` · **Owner:** release tester. Use throwaway windows, not real document names.

1. On two displays, focus an external app on one display and move the pointer to the other. Open **Find Window… → Focused Display**. Verify it shows windows on the focused-window display, not the pointer display. Disconnect that display, reopen the picker, and verify the new session uses the new focused display or reports unavailable.
2. With multiple windows of one app and other apps visible, choose **Current App**. Verify only the original foreground process's windows appear; changing selections and search terms does not re-anchor it. Open from a context without a usable source window and verify the scope does not silently fall back to All.
3. Settings → **Find Window Exclusions → Exclude App…**. Select an app, verify every Find Window scope excludes it, quit and reopen, then remove it and verify it returns. An already running cycle switcher must remain unchanged.
4. Repeat with keyboard only, VoiceOver, both profiles, no Screen Recording permission, and after Accessibility revocation. Verify selection scopes never register a new shortcut or activate a window until the user chooses it.
