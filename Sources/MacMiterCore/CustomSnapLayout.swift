import CoreGraphics
import Foundation

/// A single designated snap area within a custom snapping layout, defined by normalized coordinates (0.0 to 1.0).
public struct CustomSnapZone: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    /// Normalized rectangle relative to the screen visible area (x, y, width, height in 0.0 ... 1.0).
    public var normalizedRect: CGRect

    public init(id: UUID = UUID(), name: String, normalizedRect: CGRect) {
        self.id = id
        self.name = name
        // Clamp normalized rect to [0, 1] range and non-negative dimensions
        let clampedX = min(max(0, normalizedRect.origin.x), 1)
        let clampedY = min(max(0, normalizedRect.origin.y), 1)
        let clampedW = min(max(0.05, normalizedRect.size.width), max(0.05, 1.0 - clampedX + 1e-7))
        let clampedH = min(max(0.05, normalizedRect.size.height), max(0.05, 1.0 - clampedY + 1e-7))
        self.normalizedRect = CGRect(x: clampedX, y: clampedY, width: clampedW, height: clampedH)
    }
}

/// A complete custom window snapping layout composed of one or more snap zones.
public struct CustomSnapLayout: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    public var zones: [CustomSnapZone]

    public init(id: UUID = UUID(), name: String, zones: [CustomSnapZone]) {
        self.id = id
        self.name = name
        self.zones = zones
    }

    // MARK: - Built-in Preset Layouts

    public static let twoColumnsEqual = CustomSnapLayout(
        id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
        name: "Two Columns (50/50)",
        zones: [
            CustomSnapZone(name: "Left Column", normalizedRect: CGRect(x: 0, y: 0, width: 0.5, height: 1.0)),
            CustomSnapZone(name: "Right Column", normalizedRect: CGRect(x: 0.5, y: 0, width: 0.5, height: 1.0)),
        ]
    )

    public static let threeColumnsEqual = CustomSnapLayout(
        id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!,
        name: "Three Columns (Equal)",
        zones: [
            CustomSnapZone(name: "Left Column", normalizedRect: CGRect(x: 0, y: 0, width: 1.0 / 3.0, height: 1.0)),
            CustomSnapZone(name: "Center Column", normalizedRect: CGRect(x: 1.0 / 3.0, y: 0, width: 1.0 / 3.0, height: 1.0)),
            CustomSnapZone(name: "Right Column", normalizedRect: CGRect(x: 2.0 / 3.0, y: 0, width: 1.0 / 3.0, height: 1.0)),
        ]
    )

    public static let leftSidebar = CustomSnapLayout(
        id: UUID(uuidString: "00000000-0000-0000-0000-000000000003")!,
        name: "Left Sidebar (30/70)",
        zones: [
            CustomSnapZone(name: "Sidebar", normalizedRect: CGRect(x: 0, y: 0, width: 0.3, height: 1.0)),
            CustomSnapZone(name: "Main Area", normalizedRect: CGRect(x: 0.3, y: 0, width: 0.7, height: 1.0)),
        ]
    )

    public static let rightSidebar = CustomSnapLayout(
        id: UUID(uuidString: "00000000-0000-0000-0000-000000000004")!,
        name: "Right Sidebar (70/30)",
        zones: [
            CustomSnapZone(name: "Main Area", normalizedRect: CGRect(x: 0, y: 0, width: 0.7, height: 1.0)),
            CustomSnapZone(name: "Sidebar", normalizedRect: CGRect(x: 0.7, y: 0, width: 0.3, height: 1.0)),
        ]
    )

    public static let fourQuarters = CustomSnapLayout(
        id: UUID(uuidString: "00000000-0000-0000-0000-000000000005")!,
        name: "Four Quarters (2×2)",
        zones: [
            CustomSnapZone(name: "Top Left", normalizedRect: CGRect(x: 0, y: 0, width: 0.5, height: 0.5)),
            CustomSnapZone(name: "Top Right", normalizedRect: CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5)),
            CustomSnapZone(name: "Bottom Left", normalizedRect: CGRect(x: 0, y: 0.5, width: 0.5, height: 0.5)),
            CustomSnapZone(name: "Bottom Right", normalizedRect: CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)),
        ]
    )

    public static let focusCenter = CustomSnapLayout(
        id: UUID(uuidString: "00000000-0000-0000-0000-000000000006")!,
        name: "Focus Center (20/60/20)",
        zones: [
            CustomSnapZone(name: "Left Sidebar", normalizedRect: CGRect(x: 0, y: 0, width: 0.2, height: 1.0)),
            CustomSnapZone(name: "Focus Center", normalizedRect: CGRect(x: 0.2, y: 0, width: 0.6, height: 1.0)),
            CustomSnapZone(name: "Right Sidebar", normalizedRect: CGRect(x: 0.8, y: 0, width: 0.2, height: 1.0)),
        ]
    )

    public static let defaultPresets: [CustomSnapLayout] = [
        .twoColumnsEqual,
        .threeColumnsEqual,
        .leftSidebar,
        .rightSidebar,
        .fourQuarters,
        .focusCenter,
    ]
}

/// Snapshot of all custom snap layouts for persistence.
public struct CustomSnapLayoutSnapshot: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var layouts: [CustomSnapLayout]
    public var activeLayoutID: UUID?

    public init(
        schemaVersion: Int = CustomSnapLayoutSnapshot.currentSchemaVersion,
        layouts: [CustomSnapLayout] = CustomSnapLayout.defaultPresets,
        activeLayoutID: UUID? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.layouts = layouts
        self.activeLayoutID = activeLayoutID
    }

    public static let defaults = CustomSnapLayoutSnapshot()
}

public protocol CustomSnapLayoutStore: Sendable {
    func load() throws -> CustomSnapLayoutSnapshot
    func save(_ snapshot: CustomSnapLayoutSnapshot) throws
}

public struct FileCustomSnapLayoutStore: CustomSnapLayoutStore {
    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public static func standard() throws -> FileCustomSnapLayoutStore {
        return FileCustomSnapLayoutStore(fileURL: try AppStoragePaths.standardFile("snap-layouts.json"))
    }

    public func load() throws -> CustomSnapLayoutSnapshot {
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else { return .defaults }
        let data = try Data(contentsOf: fileURL)
        if let snapshot = try? JSONDecoder().decode(CustomSnapLayoutSnapshot.self, from: data),
           snapshot.schemaVersion <= CustomSnapLayoutSnapshot.currentSchemaVersion {
            return snapshot
        }
        try AppStoragePaths.setAside(fileURL, fileManager: fm)
        AppLog.settings.error("Custom snap layouts unreadable; reset to defaults")
        return .defaults
    }

    public func save(_ snapshot: CustomSnapLayoutSnapshot) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(snapshot).write(to: fileURL, options: .atomic)
    }
}

public final class InMemoryCustomSnapLayoutStore: CustomSnapLayoutStore, @unchecked Sendable {
    private let lock = NSLock()
    private var snapshot: CustomSnapLayoutSnapshot

    public init(initial: CustomSnapLayoutSnapshot = .defaults) {
        self.snapshot = initial
    }

    public func load() throws -> CustomSnapLayoutSnapshot {
        lock.withLock { snapshot }
    }

    public func save(_ snapshot: CustomSnapLayoutSnapshot) throws {
        lock.withLock { self.snapshot = snapshot }
    }
}
