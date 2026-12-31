# MacMiter

**Find, snap, and restore your windows.**

MacMiter is a local-first macOS menu bar utility for window search, keyboard-driven layouts, and workspaces across displays.

![Illustrated demo: search for Project Notes, open Snap Assist, and place a second window beside it](docs/media/find-and-snap.gif)

*Illustrated workflow using synthetic windows—not a recording of a real desktop. From the menu bar: **Find Window…** → choose a window → **Quick Snap → Left Half + Assist…** → choose the second window.*

- **Find and switch:** Search individual windows, narrow the scope by app or display, or use keyboard cycling. Previews are optional.
- **Snap without rearranging everything:** Fill a half with Snap Assist, target a keyboard zone, or tile two to four windows with guarded undo.
- **Restore a desk setup:** Save an arrangement and preview window and display matches before applying it.

**Native Mac+** is the default shortcut profile. **Windows Familiar** is optional. Window Shelf, clipboard history, and local settings backup are also available.

## Try the source preview

There is **no signed binary download yet**. The app targets **macOS 14 or later**; on-device acceptance on macOS 14 is still pending. Building requires Xcode with **Swift 6.2 or newer**. The source has no SwiftPM dependencies.

From the project directory (the local build is ad-hoc signed by default):

```bash
./scripts/package_app.sh
open build/MacMiter.app
```

Look for **MacMiter in the menu bar**, not in the Dock. Choose **Set Up Window Permissions…** when you’re ready to use window tools. For quick development without packaging, use `swift run MacMiterApp`.

MacMiter uses bundle ID `org.macmiter.app` and saves settings in `~/Library/Application Support/MacMiter`.

Try one real task with dummy windows using the [source preview guide](docs/source-preview.md). Tell us what worked, what didn’t, and what you normally do instead. Please don’t share private desktop or clipboard data.

## Permissions and privacy

Accessibility is for window search and placement. Screen Recording is optional and used only for in-memory window thumbnails. **Clipboard history stays in memory by default; saving it between launches is opt-in.** Launch at Login is also opt-in. MacMiter has no accounts, telemetry, or cloud dependency. See the [privacy details](PRIVACY.md) and [private security reporting instructions](SECURITY.md).

## Development

```bash
./scripts/run_checks.sh           # everything CI runs: public-tree check, swift test, xcodebuild test, packaging
./scripts/run_checks.sh --quick   # public-tree check and swift test only
```

Hosted CI is paused. Run these checks locally before pushing.

See [contributing](CONTRIBUTING.md), the [feature roadmap](docs/feature-roadmap-01-09.md), and the [verification log](docs/verification-log.md). The [release checklist](docs/RELEASE.md) separates automated tests from on-device acceptance and binary distribution. The original [icon set](docs/design/ICON.md) and [UI roadmap](docs/design/UI-ROADMAP.md) are available for review.

MacMiter source code is licensed under the [MIT License](LICENSE). The original icon artwork has a separate [CC0 1.0 dedication](Resources/ARTWORK-LICENSE.md). There is no bundled third-party code or artwork. See the [third-party notices](THIRD_PARTY_NOTICES.md) and [dependency inventory](OPEN_SOURCE_DEPENDENCIES.md).
