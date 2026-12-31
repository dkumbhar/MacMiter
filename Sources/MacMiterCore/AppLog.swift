import os

/// Central loggers. Policy (AGENTS.md): never log window titles, screenshots, clipboard data or other user
/// content. Log feature identifiers and state transitions only.
public enum AppLog {
    private static let subsystem = ApplicationIdentity.bundleIdentifier
    public static let settings = Logger(subsystem: subsystem, category: "settings")
    public static let modules = Logger(subsystem: subsystem, category: "modules")
    public static let windows = Logger(subsystem: subsystem, category: "windows")
    public static let shortcuts = Logger(subsystem: subsystem, category: "shortcuts")
    public static let capture = Logger(subsystem: subsystem, category: "capture")
    public static let dock = Logger(subsystem: subsystem, category: "dock")
}
