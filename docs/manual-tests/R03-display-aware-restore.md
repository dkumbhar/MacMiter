# R03 — Display-Aware Restore

**Status:** `BLOCKED_MANUAL` · **Owner:** release tester. Use throwaway windows. Do not include native display identifiers or private titles in shared evidence.

1. Arrange windows across two displays with different scales and save a layout. Open **Layouts → Preview…**. Verify the destinations and the matched windows before pressing **Restore**. Save another copy with titles opted in; confirm default saves do not contain titles.
2. Reconnect displays after reboot, change the primary monitor, and test portrait or negative-origin placement. When the same display is confidently identified, windows should scale to the current visible area. Disconnect a previously saved display; its entries should be skipped unless you explicitly choose a replacement. Verify identical monitors or conflicting mappings are never silently paired.
3. Open two windows from one app with title matching off. Select explicit window matches and verify no window is assigned twice. Confirm a missing or minimized window is not replaced by an unrelated app or launched.
4. Unplug after preview but before **Restore**, revoke Accessibility mid-batch, and test a resize-constrained app. Verify stale previews do not write; after partial changes, compare actual frames with the reported verified/skipped/unverified counts.
5. Restore a copy of a v1 layout from a previous build. Verify it is labeled legacy, uses previewed absolute frames, and is not converted in place. Resave the current arrangement separately. Ensure keyboard navigation and VoiceOver can operate both mapping pickers.
