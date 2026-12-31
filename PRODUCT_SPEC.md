# Product specification: public-release scope

## Users and modes
Windows switchers get familiar shortcuts and per-window navigation; Mac users can retain native behavior. Modes: Native Mac+ (default), Windows Familiar (opt-in). All overrides reversible. No complete Windows emulation.

## Core functional groups
| ID | Group | Behavior | Acceptance |
|---|---|---|---|
| F01 | Foundation | Native menu bar/settings app, module toggles, local config, startup | AC-01, AC-17 |
| F02 | Permissions | Accessibility and capture consent with graceful fallback | AC-01, AC-02, AC-03, AC-09 |
| F03 | Window registry | Discover supported individual windows, update on lifecycle events | AC-04, AC-15 |
| F04 | Switcher | Configurable window-level Alt+Tab-like switcher, reverse and cancel | AC-04, AC-05 |
| F05 | Snapping | Left/right, quadrants, maximize/restore, screen-aware bounds | AC-06, AC-07 |
| F06 | Previews | On-demand window thumbnails when authorized, title/icon fallback | AC-09 |
| F07 | Dock stability experiment | Preferred display, optional locking, immediate disable and rollback | AC-08, AC-10, AC-11 |
| F08 | Familiarity | Windows Familiar shortcut profile, conflicts, reversible Native Mac+ | AC-12, AC-13, AC-14 |
| F09 | Resilience | Display changes, sleep/wake, app exits, feature shutdown | AC-07, AC-08, AC-15, AC-16, AC-17 |
| F10 | Privacy and distribution | Local-first, notices, open-source release | AC-18, release gates |

## Approved release scope
MacMiter is being developed for public release, not as an MVP-only prototype. Features 01–09 are implemented in the source preview; see [feature status and the roadmap](docs/feature-roadmap-01-09.md) for remaining release checks. Only Accessibility and Screen Recording permissions are approved.
- **Expanded keyboard snapping (extends F05):** keyboard-driven snapping covers halves, quadrants, thirds, two-thirds, center and almost-maximize, bound through the shortcut profiles.
- **Native drag-to-edge tiling:** macOS owns default drag-to-edge behavior. The existing optional MacMiter custom edge path is experimental and defaults off for fresh settings; saved choices are preserved and coexistence still needs manual validation. No event tap or Input Monitoring permission is approved.
- **Menu-bar management:** the existing menu-bar declutter feature is in scope for release hardening and manual acceptance.
- **`clipboardHistory` (completed module, on by default):** local-only history that skips sensitive/concealed pasteboard types. Keeps text in memory by default, with explicit opt-in to local JSON and a Clear History action.
- **`workspaceLayouts` (completed module, on by default):** save, restore, rename and delete named multi-window layouts, persisted locally as JSON, with window moves routed through `WindowActionService`.
- **Deferred stubs (off by default):** `finderEnhancements` remains deferred and defaults off. The mouse enhancements and quit-on-last-window modules are not present in the current app. They need a future permission/scope approval before being enabled by default or described as available.
- **Experimental (off by default):** `dockLock` stays off, feature-flagged and kill-switchable.
- **Default-enabled modules on a fresh install:** `windowSwitcher`, `snapping`, `previews`, `clipboardHistory`, `workspaceLayouts`, `menuBarDeclutter`.

## Beyond the approved release roadmap
A persistent taskbar or replacement Dock, continuous automatic tiling, Finder interception, a general launcher, gestures, widgets, recording/OCR, display utilities, automation, plugins and advanced themes require separate scope decisions. This does not exclude the on-demand window shelf or one-shot tiling in the approved roadmap.

## Constraints
- No claim that native Dock hover injection or pinning is supported on the target OS without hardware evidence.
- Do not quit apps automatically on last-window close.
- Unsupported apps and Spaces must degrade gracefully; no promise of universal cross-Space activation.
- Window capture must not run continuously for all windows.
