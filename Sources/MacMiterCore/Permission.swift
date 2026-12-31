import Foundation

/// The only two OS permissions MacMiter is approved to use (AGENTS.md). Anything else needs approval.
public enum PermissionKind: String, CaseIterable, Sendable, Hashable {
    case accessibility
    case screenRecording

    public var displayName: String {
        switch self {
        case .accessibility: "Accessibility"
        case .screenRecording: "Screen Recording"
        }
    }

    /// Why the permission is requested, shown during onboarding.
    public var purpose: String {
        switch self {
        case .accessibility:
            "Lets MacMiter list, focus, move and resize your windows. Nothing is read from window contents."
        case .screenRecording:
            "Optional. Lets MacMiter show window thumbnails. Without it you see titles and icons instead."
        }
    }

    /// Deep link to the matching System Settings pane. On macOS 27.3 the Accessibility link still opens a
    /// Privacy & Security list (reported to lead to System & App Protection Override); verify on device.
    public var settingsURL: URL {
        let pane = self == .accessibility ? "Privacy_Accessibility" : "Privacy_ScreenCapture"
        // Constant, known-valid string.
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!
    }

    /// From macOS 27.3, apps that control other apps are no longer added to the list when they ask. The user
    /// adds MacMiter with + under System & App Protection Override. Screen Recording still lists the app.
    public func isAddedManually(on os: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> Bool {
        self == .accessibility && Self.isAtLeast(os, 27, 3)
    }

    /// The name of the System Settings list for this permission on the given macOS version.
    public func settingsPaneName(on os: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> String {
        switch self {
        case .screenRecording:
            return Self.isAtLeast(os, 15, 0) ? "Screen & System Audio Recording" : "Screen Recording"
        case .accessibility:
            if Self.isAtLeast(os, 27, 3) { return "System & App Protection Override" }
            if Self.isAtLeast(os, 27, 0) { return "Device Control and Data Access" }
            return "Accessibility"
        }
    }

    /// Numbered steps for granting the permission by hand, in the order macOS shows its dialogs. Empty when
    /// "Request Access" is enough. The quoted labels are the exact button and list names on macOS 27.3.
    public func setupSteps(on os: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> [String] {
        guard isAddedManually(on: os) else { return [] }
        let pane = settingsPaneName(on: os)
        return [
            "Open System Settings › Privacy & Security › \(pane). Click Add MacMiter… and System Settings opens there.",
            "Click + below the list, then choose MacMiter under Recently Requested. If it is not listed, choose Choose App… and select MacMiter.app.",
            "Click Override System Protections. macOS lists what an app with this access can do. These are the same five warnings for every app.",
            "Click OK next to each of the five warnings, then click Allow System & App Protection Override and enter your password or Touch ID.",
            "Return to MacMiter. This card changes to Access Granted within a second. If it does not, quit and reopen MacMiter."
        ]
    }

    /// What the permission is used for, so the user can compare it with macOS's warnings. Every statement is
    /// backed by the code: window attributes in `SystemWindowSource`, modifier and pointer monitors only.
    public struct Usage: Equatable, Sendable {
        public let uses: [String]
        public let doesNotUse: [String]
    }

    public var usage: Usage {
        switch self {
        case .accessibility:
            Usage(
                uses: [
                    "Lists your open windows: app, title, position, size and whether a window is minimized.",
                    "Focuses, moves, resizes and closes a window only when you ask: a shortcut, a snap, a drag to a screen edge, or a menu item.",
                    "Notices when you release a modifier key (⌥, ⌘, ⌃, ⇧), to finish window switching. Pointer position is read while you drag a window or use Dock Lock.",
                ],
                doesNotUse: [
                    "What you type. Only modifier keys are observed, never letters, numbers or passwords.",
                    "Your messages, mail, photos or browsing history.",
                    "The contents of windows. Titles and positions only; thumbnails need Screen Recording, which is optional.",
                    "The network. MacMiter makes no network requests.",
                ])
        case .screenRecording:
            Usage(
                uses: ["An image of the window you select, on demand, kept in memory only."],
                doesNotUse: ["Screenshots on disk, recordings, or audio.", "The network. MacMiter makes no network requests."])
        }
    }

    /// Explains the "Choose Apps" option in the macOS 27.3 dialog, or nil where it does not exist.
    public func limitedAccessNote(on os: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> String? {
        guard isAddedManually(on: os) else { return nil }
        return "macOS also offers Choose Apps, which limits MacMiter to the apps you pick. Windows of other apps "
            + "would then be left alone, so snapping and switching may only work for the apps you chose. "
            + "Override System Protections lets MacMiter manage every window."
    }

    private static func isAtLeast(_ os: OperatingSystemVersion, _ major: Int, _ minor: Int) -> Bool {
        os.majorVersion > major || (os.majorVersion == major && os.minorVersion >= minor)
    }
}

/// macOS does not distinguish "never asked" from "denied" for these permissions, so neither do we.
public enum PermissionStatus: Equatable, Sendable {
    case granted
    case notGranted
}

public struct PermissionChange: Equatable, Sendable {
    public let kind: PermissionKind
    public let status: PermissionStatus
}

/// Platform adapter over the OS permission APIs (mockable in CI).
public protocol PermissionChecking: Sendable {
    func isGranted(_ kind: PermissionKind) -> Bool
    /// Triggers the system prompt where one exists. Only call in response to a user action.
    func requestPrompt(_ kind: PermissionKind)
}
