# R05 — Keyboard-first custom snap zones

**On-device status:** `BLOCKED_MANUAL` · **Owner:** release tester. Use two displays with different scales if available and keep MacMiter custom drag snapping off.

1. Open/activate a resizable throwaway window on a secondary display, then choose **MacMiter → Quick Snap → Place in Zone…**. Confirm the panel appears on the target display; place using a digit, arrow + Return, and a clicked row on separate runs. Verify the actual frame and configured margin/gap, not only the panel disappearing.
2. Change the keyboard layout, reopen, and verify the selection persists. Delete the saved custom layout, reopen, and verify the fallback preset is explained. With more than nine valid zones, extra rows remain selectable but do not use digit bindings.
3. Press Esc, press an unassigned digit, change the candidate window or topology while the picker is open, or attempt placement against a closed/nonresizable window. No unrelated window should move. Confirm that constrained/partial placement is reported when it cannot be verified.
4. Repeat with Accessibility denied or revoked and across disable, sleep/wake, and app exit. Verify native drag-to-edge, existing snap chords, and the legacy cycle switcher are unaffected. Keyboard zones use their own layout selection and do not update the drag setting or existing per-window snap restore cache.
5. Verify panel-local keyboard access, VoiceOver labels, and light/dark mode. Record display scale, OS/build, actual pixel placement, and any failure without including private window titles.
