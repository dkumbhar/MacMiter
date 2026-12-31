import Foundation

/// Stores only ordered app identifiers, never launch paths, window IDs, titles, or thumbnails.
package struct WindowShelfPreferences: Equatable, Sendable {
    package var enabled: Bool
    package private(set) var pinnedBundles: [String] = []

    package init(enabled: Bool = false, pinnedBundles: [String] = []) {
        self.enabled = enabled
        for id in pinnedBundles { _ = pin(id) }
    }

    package func pinnedID(matching bundle: String) -> String? {
        pinnedBundles.first { $0.lowercased() == bundle.lowercased() }
    }

    @discardableResult
    package mutating func pin(_ bundle: String) -> Bool {
        let bytes = bundle.lowercased().utf8
        guard pinnedBundles.count < 64, !bytes.isEmpty, bytes.count <= 255,
              bytes.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 46 }),
              pinnedID(matching: bundle) == nil else { return false }
        pinnedBundles.append(bundle)
        return true
    }

    @discardableResult
    package mutating func unpin(_ bundle: String) -> Bool {
        guard let id = pinnedID(matching: bundle), let index = pinnedBundles.firstIndex(of: id) else { return false }
        pinnedBundles.remove(at: index)
        return true
    }

    @discardableResult
    package mutating func move(_ bundle: String, by step: Int) -> Bool {
        guard step == -1 || step == 1, let id = pinnedID(matching: bundle),
              let index = pinnedBundles.firstIndex(of: id), pinnedBundles.indices.contains(index + step) else { return false }
        pinnedBundles.swapAt(index, index + step)
        return true
    }
}

package struct FileWindowShelfStore: Sendable {
    private struct Record: Codable {
        let schemaVersion: Int
        let enabled: Bool
        let pinnedBundles: [String]
    }

    private let fileURL: URL
    package init(fileURL: URL) { self.fileURL = fileURL }

    package static func standard() throws -> Self {
        return Self(fileURL: try AppStoragePaths.standardFile("window-shelf.json"))
    }

    package func load() throws -> WindowShelfPreferences {
        let data: Data
        do { data = try Data(contentsOf: fileURL) }
        catch CocoaError.fileReadNoSuchFile { return .init() }
        guard data.count <= 32 * 1024 else { throw CocoaError(.fileReadCorruptFile) }
        let record = try JSONDecoder().decode(Record.self, from: data)
        guard record.schemaVersion == 1 else { throw CocoaError(.fileReadCorruptFile) }
        return WindowShelfPreferences(enabled: record.enabled, pinnedBundles: record.pinnedBundles)
    }

    package func save(_ preferences: WindowShelfPreferences) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(Record(schemaVersion: 1, enabled: preferences.enabled, pinnedBundles: preferences.pinnedBundles))
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: fileURL, options: .atomic)
    }
}

package struct ShelfApplication: Sendable {
    package let bundleID: String
    package let name: String
    package let url: URL

    package init(bundleID: String, name: String, url: URL) {
        self.bundleID = bundleID
        self.name = name
        self.url = url
    }
}

package protocol ShelfApplicationOpening: Sendable {
    func resolve(bundleID: String) async -> ShelfApplication?
    func open(_ app: ShelfApplication) async throws
}

package enum ShelfLaunchResult: Equatable, Sendable {
    case opened, notPinned, unavailable, failed, cancelled
}

package struct ShelfLaunchService: Sendable {
    private let opener: any ShelfApplicationOpening
    package init(opener: any ShelfApplicationOpening) { self.opener = opener }

    package func launch(_ bundleID: String, in preferences: WindowShelfPreferences) async -> ShelfLaunchResult {
        guard preferences.enabled, let saved = preferences.pinnedID(matching: bundleID) else { return .notPinned }
        guard !Task.isCancelled else { return .cancelled }
        guard let app = await opener.resolve(bundleID: saved),
              app.bundleID.lowercased() == saved.lowercased(), app.url.isFileURL,
              app.url.pathExtension.lowercased() == "app" else { return .unavailable }
        guard !Task.isCancelled else { return .cancelled }
        do { try await opener.open(app); return .opened }
        catch { return Task.isCancelled ? .cancelled : .failed }
    }
}

package enum WindowShelfRows {
    package static func windows(_ snapshot: [WindowDescriptor], excludingPID pid: pid_t,
                                accessibility: PermissionStatus) -> [WindowDescriptor] {
        guard accessibility == .granted else { return [] }
        return snapshot.filter { $0.pid != pid && $0.capabilities.contains(.focus) }
    }
}

package struct WindowShelfGroup: Identifiable, Equatable, Sendable {
    package enum ID: Hashable, Sendable {
        case bundle(String)
        case process(pid_t)
    }

    package let id: ID
    package let windows: [WindowDescriptor]
}

extension WindowShelfRows {
    /// Preserve the registry's first occurrence of each app and the MRU order within that app.
    package static func groups(_ windows: [WindowDescriptor]) -> [WindowShelfGroup] {
        var order: [WindowShelfGroup.ID] = []
        var groups: [WindowShelfGroup.ID: [WindowDescriptor]] = [:]
        for window in windows {
            let bundle = window.bundleID.flatMap { $0.isEmpty ? nil : $0.lowercased() }
            let id = bundle.map(WindowShelfGroup.ID.bundle) ?? .process(window.pid)
            if groups[id] == nil { order.append(id) }
            groups[id, default: []].append(window)
        }
        return order.compactMap { id in groups[id].map { WindowShelfGroup(id: id, windows: $0) } }
    }
}

/// Maps shelf gestures onto existing actions; the window action service still validates live state.
package enum WindowShelfCommand: Sendable {
    case focus, close, snapLeft, snapRight, moveNext, movePrevious

    package var action: WindowAction {
        switch self {
        case .focus: .focus
        case .close: .close
        case .snapLeft: .snap(.leftHalf)
        case .snapRight: .snap(.rightHalf)
        case .moveNext: .moveToNextDisplay
        case .movePrevious: .moveToPreviousDisplay
        }
    }

    package func isAvailable(for window: WindowDescriptor, snappingEnabled: Bool) -> Bool {
        switch self {
        case .focus: window.capabilities.contains(.focus)
        case .close: window.capabilities.contains(.close)
        case .snapLeft, .snapRight, .moveNext, .movePrevious:
            snappingEnabled && !window.isMinimized && window.capabilities.isSuperset(of: [.move, .resize])
        }
    }
}

package enum WindowShelfPreviewPolicy {
    package static func canDisplay(requested: WindowID, selected: WindowID?, previewsEnabled: Bool,
                                   screenRecording: PermissionStatus) -> Bool {
        requested == selected && previewsEnabled && screenRecording == .granted
    }
}
