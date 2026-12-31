import Foundation

/// Captured before the Find Window panel takes focus; never recomputed while searching.
package struct WindowScopeContext: Equatable, Sendable {
    package let frontmostPID: pid_t?
    package let focusedDisplay: DisplayID?

    package init(frontmostPID: pid_t?, focusedDisplay: DisplayID?) {
        self.frontmostPID = frontmostPID
        self.focusedDisplay = focusedDisplay
    }
}

package enum WindowScope: CaseIterable, Hashable, Sendable {
    case all, currentApp, focusedDisplay

    package func hasAnchor(_ context: WindowScopeContext) -> Bool {
        switch self {
        case .all: true
        case .currentApp: context.frontmostPID != nil
        case .focusedDisplay: context.focusedDisplay != nil
        }
    }

    package func filter(
        _ windows: [WindowDescriptor], context: WindowScopeContext, preferences: SwitcherPreferences = .init()
    ) -> [WindowDescriptor] {
        guard hasAnchor(context) else { return [] }
        return windows.filter { window in
            if let bundle = window.bundleID, preferences.excludedBundles.contains(bundle.lowercased()) { return false }
            return switch self {
            case .all: true
            case .currentApp: window.pid == context.frontmostPID
            case .focusedDisplay: window.displayID == context.focusedDisplay
            }
        }
    }
}

package struct SwitcherPreferences: Equatable, Sendable {
    package let excludedBundles: Set<String>

    package init(excludedBundles: Set<String> = []) {
        self.excludedBundles = Set(excludedBundles.compactMap { value in
            let id = value.lowercased()
            guard !id.isEmpty, id.utf8.count <= 255, id.utf8.allSatisfy({ byte in
                (97...122).contains(byte) || (48...57).contains(byte) || byte == 45 || byte == 46
            }) else { return nil }
            return id
        }.sorted().prefix(256))
    }
}

package struct FileSwitcherPreferencesStore: Sendable {
    private struct Record: Codable {
        let schemaVersion: Int
        let excludedBundles: [String]
    }

    private let fileURL: URL

    package init(fileURL: URL) { self.fileURL = fileURL }

    package static func standard() throws -> FileSwitcherPreferencesStore {
        return Self(fileURL: try AppStoragePaths.standardFile("switcher-preferences.json"))
    }

    package func load() throws -> SwitcherPreferences {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return .init() }
        let data = try Data(contentsOf: fileURL)
        guard data.count <= 128 * 1024 else { throw CocoaError(.fileReadCorruptFile) }
        let record = try JSONDecoder().decode(Record.self, from: data)
        guard record.schemaVersion == 1 else { throw CocoaError(.fileReadCorruptFile) }
        return SwitcherPreferences(excludedBundles: Set(record.excludedBundles))
    }

    package func save(_ preferences: SwitcherPreferences) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(Record(schemaVersion: 1, excludedBundles: preferences.excludedBundles.sorted()))
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: fileURL, options: .atomic)
    }
}
