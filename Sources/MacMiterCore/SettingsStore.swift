import Foundation

public protocol SettingsStore: Sendable {
    func load() throws -> AppSettings
    func save(_ settings: AppSettings) throws
}

/// Atomic JSON persistence. A missing file yields defaults. A file that cannot be decoded, or that was
/// written by a newer schema, is renamed to `<name>.unreadable` (never deleted or overwritten) and defaults
/// are returned.
public struct FileSettingsStore: SettingsStore {
    public let fileURL: URL

    public init(fileURL: URL) { self.fileURL = fileURL }

    /// `~/Library/Application Support/MacMiter/settings.json`
    public static func standard() throws -> FileSettingsStore {
        return FileSettingsStore(fileURL: try AppStoragePaths.standardFile("settings.json"))
    }

    public func load() throws -> AppSettings {
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else { return .defaults }
        let data = try Data(contentsOf: fileURL)
        if let settings = try? JSONDecoder().decode(AppSettings.self, from: data),
           settings.schemaVersion <= AppSettings.currentSchemaVersion {
            return settings
        }
        try AppStoragePaths.setAside(fileURL, fileManager: fm)
        AppLog.settings.error("Settings file unreadable or from a newer version; set aside and using defaults")
        return .defaults
    }

    public func save(_ settings: AppSettings) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(settings).write(to: fileURL, options: .atomic)
    }
}
