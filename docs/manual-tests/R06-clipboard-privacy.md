# R06 — Clipboard privacy controls

**On-device status:** `BLOCKED_MANUAL` · **Owner:** release tester. Use only test snippets. Do not paste genuine secrets to verify the marker filter.

1. Open Clipboard History → **Privacy → Pause for 15 Minutes**. Copy two test snippets elsewhere, reopen the panel, and verify neither appears. Resume, confirm those snippets are not backfilled, then copy a fresh snippet and verify it appears. Repeat by allowing pause to expire and across a short sleep/wake cycle. Pause is session-only, not retained on quit.
2. Arm **Ignore Next Observed Copy**. First choose an existing item in MacMiter to copy back, then make two distinct copies with time for the poller to observe each. Verify MacMiter's own copy-back did not disarm the control, the first external change is ignored, and the next is captured. Rapid changes between polls are not individually detectable.
3. Pin one test item. In Settings choose **24 Hours** (or use a test fixture dated more than one day ago); confirm the old unpinned test item expires and the pin remains. Check persistence off, persistence on, and restart. Retention applies to unpinned items; marker-based exclusion is not a guarantee against unmarked sensitive text.
4. **Clear Unpinned** keeps pins. **Clear All Including Pins** requires confirmation and does not change the system clipboard. Cancel once, then confirm and restart; verify the app-owned current history and its recovery copy are gone. With an unwritable disposable test location, verify warning/retry and no reload in the current process. MacMiter does not claim secure erasure or removal of backups.
5. Repeat keyboard-only and with VoiceOver; Escape outside a confirmation should dismiss the panel, while confirmation controls should still receive their own keyboard events.


## Fresh install and migration check

Using a disposable Mac account, confirm **Save clipboard history between launches** is off at first. Copy a test clip and check it appears only for that session; restart MacMiter and confirm it is not restored. Opt in explicitly and check the next test clip persists. Turn persistence off and verify the saved file is removed. On upgrade, confirm an explicit on or off choice is retained. An old history file without a saved opt-in must not load or be silently deleted; use **Clear All Including Pins** to remove it.
