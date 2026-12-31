import Foundation

/// Pure selection state of one switcher session. Windows are in most-recently-used order, so index 0 is the
/// window that already has focus and the first "next" lands on index 1, like Alt+Tab.
public struct SwitcherState: Equatable, Sendable {
    public private(set) var windows: [WindowDescriptor]
    public private(set) var selectedIndex: Int
    public private(set) var filterQuery: String

    /// Cached filter result, rebuilt only when `windows` or `filterQuery` changes, not on every key press.
    private var visible: [WindowDescriptor]

    public init(windows: [WindowDescriptor], reverse: Bool = false, filterQuery: String = "") {
        self.windows = windows
        self.filterQuery = filterQuery
        self.visible = Self.filter(windows, query: filterQuery)
        selectedIndex = visible.count < 2 ? 0 : (reverse ? visible.count - 1 : 1)
    }

    public var visibleWindows: [WindowDescriptor] { visible }

    private static func filter(_ windows: [WindowDescriptor], query: String) -> [WindowDescriptor] {
        guard !query.isEmpty else { return windows }
        return windows.filter { ($0.title ?? "").localizedCaseInsensitiveContains(query) }
    }

    public var isEmpty: Bool { visibleWindows.isEmpty }

    public var selected: WindowDescriptor? {
        let current = visibleWindows
        return current.indices.contains(selectedIndex) ? current[selectedIndex] : nil
    }

    public mutating func setFilter(_ query: String) {
        filterQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        visible = Self.filter(windows, query: filterQuery)
        selectedIndex = 0
    }

    public mutating func advance(forward: Bool) {
        let count = visible.count
        guard count > 0 else { return }
        selectedIndex = (selectedIndex + (forward ? 1 : count - 1)) % count
    }

    /// A window closed while the switcher was open. The selection stays on the same window, or moves to
    /// the one that took its place.
    public mutating func remove(_ id: WindowID) {
        guard let index = windows.firstIndex(where: { $0.id == id }) else { return }
        windows.remove(at: index)
        visible = Self.filter(windows, query: filterQuery)
        let count = visible.count
        if count == 0 {
            selectedIndex = 0
        } else if index < selectedIndex {
            selectedIndex -= 1
        } else if selectedIndex >= count {
            selectedIndex = 0
        }
    }
}

/// Keycap hints rendered in the switcher footer for keyboard navigation.
public struct SwitcherFooterHints: Equatable, Sendable {
    public var nextChord: String
    public var previousChord: String
    public var closeChord: String
    public var cancelChord: String
    public var allowsArrows: Bool

    public init(
        nextChord: String = "⇥",
        previousChord: String = "⇧⇥",
        closeChord: String = "W",
        cancelChord: String = "⎋",
        allowsArrows: Bool = true
    ) {
        self.nextChord = nextChord
        self.previousChord = previousChord
        self.closeChord = closeChord
        self.cancelChord = cancelChord
        self.allowsArrows = allowsArrows
    }

    public static func forProfile(_ profile: ProfileID, snappingActive: Bool = true) -> SwitcherFooterHints {
        let next = ProfileCatalog.bindings(for: profile).first { $0.id == .switcherNext }?.chord
            ?? KeyChord(keyCode: KeyCode.tab, modifiers: [.option])
        let snap = snappingActive
            ? Set(ProfileCatalog.bindings(for: profile).filter { $0.feature == .snapping }.map(\.chord)) : []
        return forSwitcher(next: next, snapChords: snap)
    }

    /// Hints for the switcher chord actually registered, so a recorded shortcut shows in the footer.
    /// Arrows are shown only when the held modifiers plus ←/→ are not taken by a snap chord.
    public static func forSwitcher(next: KeyChord, snapChords: Set<KeyChord> = []) -> SwitcherFooterHints {
        let held = next.modifiers.subtracting(.shift)
        let key = KeyChord.keyName(next.keyCode)
        let arrows: Set<KeyChord> = [
            KeyChord(keyCode: KeyCode.leftArrow, modifiers: held), KeyChord(keyCode: KeyCode.rightArrow, modifiers: held),
        ]
        return SwitcherFooterHints(
            nextChord: KeyChord(keyCode: next.keyCode, modifiers: held).displayString,
            previousChord: "⇧" + key,
            closeChord: "W",
            cancelChord: "⎋",
            allowsArrows: arrows.isDisjoint(with: snapChords)
        )
    }
}

/// UI adapter for the switcher (an AppKit panel in production, a recorder in tests).
@MainActor
public protocol SwitcherPresenting: AnyObject, Sendable {
    func show(_ state: SwitcherState)
    func update(_ state: SwitcherState)
    /// Called at most once per selection for the selected window only. A fallback means "show title and icon".
    func setPreview(_ preview: WindowPreview, for id: WindowID)
    func hide()
}

extension SwitcherPresenting {
    public func setHints(_ hints: SwitcherFooterHints) {}
}
