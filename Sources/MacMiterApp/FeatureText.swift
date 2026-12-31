import MacMiterCore

extension FeatureID {
    var title: String {
        switch self {
        case .windowSwitcher: "Window switcher"
        case .snapping: "Window snapping"
        case .previews: "Window previews"
        case .clipboardHistory: "Clipboard history"
        case .menuBarDeclutter: "Menu bar declutter"
        case .finderEnhancements: "Finder cut & navigation"
        case .workspaceLayouts: "Workspace layouts"
        case .dockLock: "Dock lock (experimental)"
        }
    }

    var summary: String {
        switch self {
        case .windowSwitcher: "Switch between individual windows with an Alt+Tab-style switcher or search from the menu bar."
        case .snapping: "Snap windows to halves, quadrants and maximize."
        case .previews: "Show window thumbnails when you allow screen recording; otherwise titles and icons."
        case .clipboardHistory: "Keep recent clipboard text in memory by default. Disk storage is optional; recognized sensitive markers are skipped."
        case .menuBarDeclutter: "Hide unused menu bar icons behind an expandable separator to keep your menu bar clean."
        case .finderEnhancements: "Deferred, off by default: not yet available pending future permission and scope approval. Planned: Cmd+X cut and paste, F2 rename, and Enter open in Finder."
        case .workspaceLayouts: "Save and restore multi-window screen arrangements across displays."
        case .dockLock: "Experiment, off by default. This version only observes the pointer reaching the Dock edge of a secondary display and counts it; it does not move the Dock or the pointer."
        }
    }

    var howToUse: String {
        switch self {
        case .windowSwitcher:
            "Press Next Window or Previous Window (see the Shortcuts tab) to open the switcher. Keep holding the modifier keys and tap Tab to cycle, add Shift (⇧) to go backward, press W to close the selected window, or press Esc to cancel. Release the modifier keys to focus the selected window. For text search, choose Find Window from the MacMiter menu."
        case .snapping:
            "Applies to the currently focused window using any Window Snapping shortcut or Menu Bar → Quick Snap. 'Restore previous size' works only for windows snapped during the current session. Display moves cycle across connected monitors."
        case .previews:
            "Not a separate window — adds live thumbnails inside the Window Switcher. Only the currently selected card is captured on demand (up to 480×300 px, cached in memory for 3 seconds, never written to disk). Needs Screen Recording permission; minimized windows and denied permissions fall back to the app icon and title."
        case .clipboardHistory:
            "Records copied text while enabled and skips concealed or password-manager items. Press the toggle shortcut or open Menu Bar → Clipboard History. Inside the panel, use ↑/↓ to select, Return (↩) to copy the item back to the clipboard and close, or Esc to dismiss. Pin items to keep them handy."
        case .menuBarDeclutter:
            "Hold ⌘ (Command) and drag icons in your menu bar to position the separator '|'. Icons to the left of the separator will be hidden when collapsed. Click the '>' / '<' arrow or press the shortcut to reveal or hide icons."
        case .finderEnhancements:
            "Deferred and disabled by default pending future permission and scope approval. No active shortcuts in this version."
        case .workspaceLayouts:
            "No global shortcut is required. Arrange your windows, enter a layout name below, and click Save Current. Restore saved layouts here or from Menu Bar → Layouts; matching windows are moved and resized within each display's visible area."
        case .dockLock:
            "Observation-only experiment, off by default. Counts when the pointer reaches the Dock edge of a secondary display without moving the Dock or blocking input. Use Menu Bar → Emergency Stop: Dock Lock to turn it off immediately."
        }
    }

    var systemImage: String {
        switch self {
        case .windowSwitcher: "rectangle.2.swap"
        case .snapping: "rectangle.split.2x1"
        case .previews: "photo.on.rectangle.angled"
        case .clipboardHistory: "doc.on.clipboard"
        case .menuBarDeclutter: "menubar.arrow.down.rectangle"
        case .finderEnhancements: "folder"
        case .workspaceLayouts: "square.grid.2x2"
        case .dockLock: "lock.rectangle.on.rectangle"
        }
    }
}

extension BindingID {
    var explanation: String {
        switch self {
        case .switcherNext:
            "Opens the Window Switcher and selects the next window. Keep holding the modifier keys and tap to cycle forward; release to focus."
        case .switcherPrevious:
            "Opens the Window Switcher and selects the previous window. Keep holding the modifier keys and tap to cycle backward; release to focus."
        case .switcherLeft:
            "Moves selection to the previous window while the switcher is open."
        case .switcherRight:
            "Moves selection to the next window while the switcher is open."
        case .switcherClose:
            "Closes the currently selected window while the switcher is open."
        case .switcherCancel:
            "Dismisses the Window Switcher without changing focus."
        case .snapLeftHalf:
            "Resizes the focused window to fill the left half of its display."
        case .snapRightHalf:
            "Resizes the focused window to fill the right half of its display."
        case .snapTopHalf:
            "Resizes the focused window to fill the top half of its display."
        case .snapBottomHalf:
            "Resizes the focused window to fill the bottom half of its display."
        case .snapTopLeft:
            "Resizes the focused window to the top-left quarter of its display."
        case .snapTopRight:
            "Resizes the focused window to the top-right quarter of its display."
        case .snapBottomLeft:
            "Resizes the focused window to the bottom-left quarter of its display."
        case .snapBottomRight:
            "Resizes the focused window to the bottom-right quarter of its display."
        case .snapLeftThird:
            "Resizes the focused window to the left third of its display."
        case .snapCenterThird:
            "Resizes the focused window to the middle third of its display."
        case .snapRightThird:
            "Resizes the focused window to the right third of its display."
        case .snapLeftTwoThirds:
            "Resizes the focused window to the left two-thirds of its display."
        case .snapRightTwoThirds:
            "Resizes the focused window to the right two-thirds of its display."
        case .snapCenter:
            "Centers the focused window at 75% width × 80% height on its current display."
        case .snapAlmostMaximize:
            "Centers the focused window at 90% width × 90% height on its current display."
        case .snapMaximize:
            "Expands the focused window to fill the display's visible frame (excluding menu bar and Dock)."
        case .snapRestore:
            "Restores the focused window's previous frame (only for windows snapped during the current session)."
        case .snapNextDisplay:
            "Moves the focused window to the next connected display."
        case .snapPreviousDisplay:
            "Moves the focused window to the previous connected display."
        case .clipboardToggle:
            "Opens or closes the Clipboard History panel. Inside, use ↑/↓ to select, Return (↩) to copy back to the clipboard, and Esc to close."
        case .menuBarToggle:
            "Toggles whether hidden menu bar items are expanded or collapsed."
        default:
            "Triggers this MacMiter action when pressed."
        }
    }
}

extension PermissionKind {
    var systemImage: String {
        switch self {
        case .accessibility: "hand.raised.app.fill"
        case .screenRecording: "record.circle.fill"
        }
    }
}
