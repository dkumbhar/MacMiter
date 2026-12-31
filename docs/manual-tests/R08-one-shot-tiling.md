# R08 — One-Shot Tiling

**Status:** `BLOCKED_MANUAL` · **Owner:** release tester. Use throwaway windows and record the display layout, scales, OS, build, and actual behavior.

1. Focus a window on the display to tile. Open **MacMiter → Quick Snap → Tile Open Windows…**, select two, three, and four eligible windows in separate runs, and compare the preview with the actual frames after **Tile**. Verify margins/gaps and that no other window moved.
2. Repeat on a portrait secondary display at a different backing scale and move the pointer to another display before opening. The focused window's display, not the pointer, should determine the candidates.
3. Use **Undo Last Tiling…** and confirm unchanged surviving windows return to their original frames. Move one tiled window manually before undo, or close it; it should be skipped, never overwritten. Undo is one-shot, in memory only.
4. Unplug a display, revoke Accessibility, or close the panel during a batch. Verify no remaining writes occur after interruption is detected and compare the summary with actual frames. Test an app that constrains window size; a partial move must not be reported as verified placement.
5. Verify keyboard-only selection, VoiceOver, appearance, and that the command never automatically reopens or retiles on focus change, restart, or wake.
