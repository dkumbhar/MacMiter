# Test strategy and acceptance gates

## Automation layers
- Unit: geometry, profile serialization/migration, capability state transitions, shortcut conflicts, stale window handling, display fallback, cancellation.
- Integration on macOS runner: protocol-backed adapters and actual public API smoke tests where permissions allow.
- UI: settings toggles, profile changes, keyboard navigation and accessibility labels.
- Manual on physical target Mac: AX consent/revocation, capture consent, 1/2/3 displays, sleep/wake, native Dock experiment, multiple applications and Spaces.

## Environment matrix
- Required: test on a real Mac running the minimum supported macOS version and one running a newer version. Test each architecture included in a downloadable build; an Apple silicon build does not verify Intel support.
- Display configurations: internal only; internal + external; external disconnect/reconnect; changed primary display; different scale factors.
- Applications: Finder, Safari, Terminal, a multi-window app, a full-screen app, and a permission-restricted app where available.
- Permission states: never requested, granted, denied, revoked while running.

## Provisional performance targets (measure, do not assume)
Warm switcher appearance p95 <150 ms; hotkey dispatch p95 <100 ms; snap action p95 <200 ms; idle CPU <1% and idle memory <150 MB with MVP modules on. Measure on named Mac model, OS build, app count, window count, display topology, sample duration and method (Instruments/Activity Monitor). Failures trigger investigation, not unapproved target relaxation.

## CI commands
Run `./scripts/run_checks.sh`, which runs the same steps as the CI workflow: the public-tree check, `swift test`, `xcodebuild test -scheme MacMiter-Package -destination 'platform=macOS'` and a packaging smoke test. Hosted CI is paused; its automatic triggers are commented out in `.github/workflows/ci.yml` and it can still be run by hand from the Actions tab. Automated tests do not establish Accessibility authorization, Dock behavior, physical display behavior, or Screen Recording on a user’s Mac.

## Acceptance coverage

Follow the [acceptance cases](tests/ACCEPTANCE_CASES.md) for foundation, permissions, switching, snapping, capture, profiles, resilience, and offline behavior. The [feature status table](docs/feature-roadmap-01-09.md) links the nine feature-specific checks. Record outcomes in the [verification log](docs/verification-log.md) without private window titles or clipboard entries.

## Release exit criteria
All applicable AC-01–AC-18 and R01–R09 cases passed with linked evidence; unsupported Dock-lock may be explicitly disabled and documented after approval. No unresolved critical defects. MIT copyright and permission notice, artwork dedication, and source/version mapping complete. Signed/notarized distribution verified on target OS; if credentials unavailable, only development builds may be declared ready.
