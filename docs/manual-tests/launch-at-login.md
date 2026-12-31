# Launch at Login — on-device checks

**Status:** `BLOCKED_MANUAL` · **Owner:** release tester. Use a packaged local build, not `swift run`. These steps change your user's Login Items; only run them intentionally.

1. On a clean test account and before enabling anything, confirm **Settings → General → Launch MacMiter at login** is off and MacMiter has not registered itself.
2. Enable it. If macOS indicates approval is required, use **Open Login Items…**, approve MacMiter, and return to the app. The displayed state should follow the system setting, including changes made outside MacMiter.
3. Quit, sign out, and sign back in. MacMiter should appear in the menu bar without a Dock icon and without repeatedly interrupting the login session for preview permission. Window features still depend on Accessibility authorization.
4. Disable the switch, sign out and back in, and verify MacMiter no longer launches. Repeat after moving or replacing a disposable copy of the bundle; document platform behavior rather than assuming a moved or re-signed app retains permission.
5. On a macOS 14 machine, check packaged launch, Accessibility, login-item registration/removal, and a preview with optional Screen Recording. The deployment-target build on a newer host does not verify these behaviors on macOS 14.
