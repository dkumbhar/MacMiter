# MacMiter: next UI improvements

**Design direction:** Make MacMiter feel like a native window utility, not a second desktop. Keep the menu bar narrow, make Settings easy to scan, and make every window-changing action tell the user exactly what will move. These are proposed improvements, not new release gates unless selected.

## 1. Replace the long General page with a sidebar

The current General tab puts core features, startup, import/export and per-module options on one scrolling page. Keep the existing services and settings stores, but split the SwiftUI presentation into smaller views with predictable destinations.

```text
Settings
├─ General                 Launch at login, profile, default behavior
├─ Window Management       Switcher, Snap Assist, Zones, Layouts, Window Shelf
├─ Shortcuts & Profiles    Searchable bindings, conflicts, Native Mac+ / Windows Familiar
├─ Clipboard & Privacy     Pause, retention, local storage, intentional clear
├─ Permissions             Accessibility and optional preview permission
├─ Backup & Restore        Local import preview, apply on relaunch, undo
└─ Advanced                Menu-bar declutter and clearly marked experiments
```

Start with General, Window Management, and Shortcuts. Replace tall explanatory cards with compact sections: one short sentence, one primary action, details only where needed. Retain the current Settings deep links and reinforce states with text and symbols, not color alone. This is the highest-value structural improvement because it makes existing features discoverable without a visual overhaul.

## 2. Put everyday commands first in the menu bar

Show Find Window, Quick Snap, Layouts, and Clipboard History before configuration. Place Window Shelf with window commands when enabled. Show the current profile once and use actual configured shortcut labels rather than fixed examples. Move experiments and emergency controls into a clearly named Advanced section without hiding a kill switch while its experiment is running. This changes presentation only, not hotkey ownership.

## 3. Make every picker look and behave like part of the same app

Give Find Window, Window Shelf, Snap Assist, and Place in Zone a shared visual vocabulary: app icon and title row, clear selected state, visible keyboard hint, and a restrained background. Use search focus, arrow navigation, Return, and Escape consistently where the interaction permits. Keep Find Window and Shelf distinct: fast search versus pinned apps and browsing. Keep the ordinary hold-to-cycle switcher non-activating. Reuse presentation components without merging input ownership or forcing capture permission.

## 4. Show the placement and the result on the same screen

For workspace restore and tiling, pair a display diagram with numbered window rows and a compact summary. Empty positions should say why: monitor missing, window unavailable, ambiguous match, or unsupported. After applying, leave **Undo Last Tiling** or **Review skipped windows** next to the result. Preserve the guarded undo rules and never call an unverified AX move successful. Put finish states where the user just acted instead of in a disconnected Settings banner.

## 5. Add permission guidance one feature at a time

On first use, explain why Accessibility is needed and link directly to the appropriate settings. Request Screen Recording only from a preview-related action, with a visible titles/icons fallback. Show approval-required and unavailable states in their feature context. Use the same pattern for Launch at Login: request from the switch, let macOS handle approval, and offer a direct Login Items button if approval is pending.

**Order:** settings sidebar → command/menu cleanup → shared chooser components → placement previews/results → contextual onboarding. Validate each slice with keyboard-only navigation, VoiceOver, light/dark appearance, a notched display, and a secondary monitor before changing another surface.
