# Project rules

These rules apply to every change, whoever makes it. Source comments and tests cite them by section.

## Scope
Follow the scope in PRODUCT_SPEC.md, not the whole future backlog. The project code is **MIT**; the original icon artwork is **CC0-1.0**. Do not add monetization, accounts, tracking, or cloud dependencies. Keep Native Mac+ and Windows Familiar as reversible configuration profiles.

## Workflow
1. Write a failing test first where feasible, make the smallest change that passes it, then run the full suite with `./scripts/run_checks.sh`.
2. Record what you ran and what it showed in `docs/verification-log.md`: commands, results, macOS and Xcode versions.
3. Do not mark a manual hardware case as passed without running it.
4. Do not implement post-MVP features without an explicit scope change.

## Stop and ask before
- Missing build SDK, uncertain deployment target or unavailable required public API.
- Any proposed third-party code or asset with unclear provenance or unreviewed terms, or terms that would conflict with distributing the combined app as documented.
- Need for private APIs, Dock injection, SIP disabling, undocumented system modification, or elevated privilege.
- New entitlements or system permissions beyond Accessibility and Screen Recording without approval.
- Changes to shared service contracts, global event ownership, or deployment architecture.
- A critical acceptance failure that cannot be resolved within the task; do not mask failures or weaken tests.
- Signing/notarization credentials unavailable: continue local builds, STOP before public distribution.

## Coding rules
- Swift, SwiftUI for settings, AppKit for window-level UI and system integration; use public Apple APIs only.
- One `WindowRegistry`, `WindowActionService`, `DisplayRegistry`, `ShortcutService`, `InputEventService`, `PermissionService`, and `CapabilityRegistry`.
- Exactly one owner for each global event tap/hotkey registration. All feature modules subscribe to typed events; no duplicate polling loops.
- Use protocol-driven adapters for Accessibility and capture, dependency injection for tests, structured concurrency, main-actor UI updates, cancellation and bounded caches.
- Never force-unwrap data from AX APIs; time out inaccessible apps, handle stale windows and partial failures.
- On permission denial/revocation, show explanatory state and preserve nonprivileged functionality.
- Dock-lock experiment is default OFF, feature-flagged, kill-switchable, and must never trap pointer or block input. If safe native-Dock behavior cannot be demonstrated, ship disabled with documented limitation.
- Do not run shell scripts from untrusted window titles, clipboard data or plugin content.
- No telemetry by default, no network dependency for core features, no logging of window titles or screenshots by default.
- Accessibility, keyboard-only navigation, VoiceOver labels and dark/light mode required for new UI.

## Test rules
- Every task needs unit tests; API boundaries need integration tests; user features need acceptance cases and evidence.
- Run `swift test` for Swift packages and `xcodebuild test` for app test schemes when available; record exact commands and results.
- CI can use protocol mocks but must not pretend to verify Dock, Accessibility authorization, ScreenCaptureKit or physical monitor behavior.
- Test permission denied/granted/revoked, display removal, window destruction, hotkey conflicts, app restart, module disable, sleep/wake, and safe rollback.
- Measure performance on named hardware and workload; targets in TEST_PLAN.md are provisional, not automatic pass claims.
- Never skip or relax tests just to get a green build. Mark blocked cases with a reason and owner.

## Definition of done
Task has code, documented API/contracts, passing executable tests, no regression in full available suite, license/notice updates if relevant, and evidence in verification log. MVP release additionally requires manual Mac acceptance, security review, source bundle compliance, signing/notarization and release checklist. No release from CI mocks alone.
