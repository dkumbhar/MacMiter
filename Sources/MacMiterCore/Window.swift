import CoreGraphics
import Foundation

/// Session-scoped window identity issued by `WindowRegistry`. Never derived from a title, and never
/// persisted: after an app restart every window gets a new ID.
public struct WindowID: Hashable, Sendable {
    public let rawValue: UUID
    public init() { rawValue = UUID() }
}

/// Opaque handle issued by a `WindowSource` for one underlying window (an AX element in production).
/// Stable for the life of that window within a session.
public struct WindowToken: Hashable, Sendable {
    public let pid: pid_t
    public let serial: UInt64
    public init(pid: pid_t, serial: UInt64) {
        self.pid = pid
        self.serial = serial
    }
}

public struct WindowCapabilities: OptionSet, Sendable, Hashable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }
    public static let focus = WindowCapabilities(rawValue: 1 << 0)
    public static let move = WindowCapabilities(rawValue: 1 << 1)
    public static let resize = WindowCapabilities(rawValue: 1 << 2)
    public static let close = WindowCapabilities(rawValue: 1 << 3)
}

public struct WindowDescriptor: Equatable, Sendable, Identifiable {
    public let id: WindowID
    public let bundleID: String?
    public let pid: pid_t
    /// Shown to the user only. Never used as identity and never logged.
    public let title: String?
    /// Top-left-origin global coordinates (see `DisplayDescriptor`).
    public let frame: CGRect
    public let displayID: DisplayID?
    public let isMinimized: Bool
    public let capabilities: WindowCapabilities

    public init(
        id: WindowID, bundleID: String?, pid: pid_t, title: String?, frame: CGRect,
        displayID: DisplayID?, isMinimized: Bool, capabilities: WindowCapabilities
    ) {
        self.id = id
        self.bundleID = bundleID
        self.pid = pid
        self.title = title
        self.frame = frame
        self.displayID = displayID
        self.isMinimized = isMinimized
        self.capabilities = capabilities
    }
}

public enum WindowEvent: Equatable, Sendable {
    case added(WindowDescriptor)
    case updated(WindowDescriptor)
    case removed(WindowID)
    /// The window became the most recently used one.
    case focused(WindowID)
}

public protocol WindowRegistryProtocol: Sendable {
    /// Eligible windows, most recently used first.
    func snapshot() async -> [WindowDescriptor]
    func events() -> AsyncStream<WindowEvent>
}

// MARK: - Platform adapter contract

public struct AppInfo: Equatable, Sendable {
    public let pid: pid_t
    public let bundleID: String?
    public init(pid: pid_t, bundleID: String?) {
        self.pid = pid
        self.bundleID = bundleID
    }
}

public struct RawWindow: Equatable, Sendable {
    public let token: WindowToken
    public let title: String?
    public let frame: CGRect
    public let isMinimized: Bool
    /// True for standard, user-visible windows. Palettes, popovers and helper windows are not eligible.
    public let isEligible: Bool
    public let capabilities: WindowCapabilities

    public init(
        token: WindowToken, title: String?, frame: CGRect, isMinimized: Bool, isEligible: Bool,
        capabilities: WindowCapabilities
    ) {
        self.token = token
        self.title = title
        self.frame = frame
        self.isMinimized = isMinimized
        self.isEligible = isEligible
        self.capabilities = capabilities
    }
}

public enum WindowSourceEvent: Equatable, Sendable {
    case appLaunched(AppInfo)
    case appTerminated(pid_t)
    /// Something about this app's windows changed (created, destroyed, moved, resized, retitled...).
    case windowsChanged(pid_t)
    case focusChanged(pid_t)
}

public enum WindowQueryError: Error, Equatable, Sendable {
    case permissionDenied
    case timeout
    case appGone
    case failure
}

/// Accessibility + NSWorkspace, behind a protocol so the registry is testable in CI.
public protocol WindowSource: Sendable {
    func runningApps() -> [AppInfo]
    func windows(of pid: pid_t) async throws(WindowQueryError) -> [RawWindow]
    func focusedWindow() async -> WindowToken?
    /// Installing observers happens when the stream is created and they are removed when it terminates.
    func events() -> AsyncStream<WindowSourceEvent>
}
