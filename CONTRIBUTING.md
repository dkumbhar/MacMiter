# Contributing to MacMiter

MacMiter is a source preview. Small fixes and reproducible feedback are welcome. Before proposing a large feature, new dependency, or new system permission, open an issue to discuss scope and tradeoffs.

1. Build with Xcode and Swift 6.2 or newer. See the [README](README.md) and [project rules](AGENTS.md).
2. Add a failing test where feasible, then run `./scripts/run_checks.sh`. It runs `swift test`, `xcodebuild test -scheme MacMiter-Package -destination 'platform=macOS'`, the public-tree check and a packaging smoke test. Hosted CI is paused, so run it before you push.
3. If the change touches macOS permissions, focus, physical displays, Dock behavior, or sleep/wake, describe what you tested on-device and what remains unverified. Mock tests are not hardware evidence.
4. Keep changes focused. Preserve accessibility, keyboard-only navigation, both shortcut profiles, and an offline core.

Submit only code or artwork that you have the right to contribute. By intentionally submitting source code or documentation for inclusion, you license it under this repository’s [MIT license](LICENSE), which permits reuse, including commercial reuse. Keep existing notices and disclose provenance for external material; do not copy reference-only code or assets into a pull request. The original icon set has a separate [CC0 dedication](Resources/ARTWORK-LICENSE.md).

Share test results, not private window titles or clipboard contents. Treat other contributors respectfully. Report vulnerabilities [privately](SECURITY.md).
