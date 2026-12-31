import CoreGraphics
import Foundation

/// User-configurable settings for window snapping, margins, centering, and edge drag zones.
public struct SnapSettings: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    /// Margin between window edges and the screen / display visible bounds (in points).
    public var outerMargin: CGFloat
    /// Gap between adjacent snapped windows (in points).
    public var innerGap: CGFloat
    /// Margin for almost-maximize (in points).
    public var almostMaximizeMargin: CGFloat
    /// Proportion of screen dimensions for true center snap (default 0.8 = 80%).
    public var centerProportion: CGFloat
    /// Whether dragging a window to screen edges or custom zones triggers snap previews and actions.
    public var edgeSnappingEnabled: Bool
    /// Distance from display border to engage edge snapping (in points).
    public var edgeThreshold: CGFloat
    /// Currently active custom layout ID used for drag snapping (if any).
    public var activeCustomLayoutID: UUID?

    public init(
        schemaVersion: Int = SnapSettings.currentSchemaVersion,
        outerMargin: CGFloat = 0,
        innerGap: CGFloat = 0,
        almostMaximizeMargin: CGFloat = 20,
        centerProportion: CGFloat = 0.80,
        edgeSnappingEnabled: Bool = false,
        edgeThreshold: CGFloat = 20,
        activeCustomLayoutID: UUID? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.outerMargin = max(0, outerMargin)
        self.innerGap = max(0, innerGap)
        self.almostMaximizeMargin = max(0, almostMaximizeMargin)
        self.centerProportion = min(max(0.2, centerProportion), 1.0)
        self.edgeSnappingEnabled = edgeSnappingEnabled
        self.edgeThreshold = max(4, edgeThreshold)
        self.activeCustomLayoutID = activeCustomLayoutID
    }

    public static let defaults = SnapSettings()
}

public protocol SnapSettingsStore: Sendable {
    func load() throws -> SnapSettings
    func save(_ settings: SnapSettings) throws
}

public struct FileSnapSettingsStore: SnapSettingsStore {
    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public static func standard() throws -> FileSnapSettingsStore {
        return FileSnapSettingsStore(fileURL: try AppStoragePaths.standardFile("snap-settings.json"))
    }

    public func load() throws -> SnapSettings {
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else { return .defaults }
        let data = try Data(contentsOf: fileURL)
        if let settings = try? JSONDecoder().decode(SnapSettings.self, from: data),
           settings.schemaVersion <= SnapSettings.currentSchemaVersion {
            return settings
        }
        try AppStoragePaths.setAside(fileURL, fileManager: fm)
        AppLog.settings.error("Snap settings unreadable or newer version; reset to defaults")
        return .defaults
    }

    public func save(_ settings: SnapSettings) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(settings).write(to: fileURL, options: .atomic)
    }
}

public final class InMemorySnapSettingsStore: SnapSettingsStore, @unchecked Sendable {
    private let lock = NSLock()
    private var settings: SnapSettings

    public init(initial: SnapSettings = .defaults) {
        self.settings = initial
    }

    public func load() throws -> SnapSettings {
        lock.withLock { settings }
    }

    public func save(_ settings: SnapSettings) throws {
        lock.withLock { self.settings = settings }
    }
}
