import CoreGraphics
import Foundation

public struct SavedWindowFrame: Codable, Equatable, Sendable {
    public let bundleID: String?
    public let title: String?
    public let frame: CGRect
    public let displayID: DisplayID?
    package var slotID: UUID?
    package var normalizedFrame: CGRect?

    public init(bundleID: String?, title: String?, frame: CGRect, displayID: DisplayID?) {
        self.bundleID = bundleID
        self.title = title
        self.frame = frame
        self.displayID = displayID
    }
}

public struct WorkspaceLayout: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    public let createdAt: Date
    public var frames: [SavedWindowFrame]
    package var displaySlots: [WorkspaceDisplaySlot]?

    public init(id: UUID = UUID(), name: String, createdAt: Date = Date(), frames: [SavedWindowFrame]) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.frames = frames
    }
}

public struct WorkspaceLayoutsSnapshot: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 2

    public var schemaVersion: Int
    public var layouts: [WorkspaceLayout]

    public init(schemaVersion: Int = WorkspaceLayoutsSnapshot.currentSchemaVersion, layouts: [WorkspaceLayout] = []) {
        self.schemaVersion = schemaVersion
        self.layouts = layouts
    }
}

public protocol WorkspaceLayoutStoring: Sendable {
    func load() throws -> [WorkspaceLayout]
    func save(_ layouts: [WorkspaceLayout]) throws
}

/// Atomic JSON persistence for saved workspace layouts. A missing file yields an empty list.
/// A file that cannot be decoded, or that was written by a newer schema, is renamed to
/// `<name>.unreadable` (never deleted or overwritten) and an empty list is returned.
public struct FileWorkspaceLayoutStore: WorkspaceLayoutStoring {
    public let fileURL: URL

    public init(fileURL: URL) { self.fileURL = fileURL }

    /// `~/Library/Application Support/MacMiter/layouts.json`
    public static func standard() throws -> FileWorkspaceLayoutStore {
        return FileWorkspaceLayoutStore(fileURL: try AppStoragePaths.standardFile("layouts.json"))
    }

    public func load() throws -> [WorkspaceLayout] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else { return [] }
        let data = try Data(contentsOf: fileURL)
        let decoder = JSONDecoder()
        if let snapshot = try? decoder.decode(WorkspaceLayoutsSnapshot.self, from: data),
           snapshot.schemaVersion <= WorkspaceLayoutsSnapshot.currentSchemaVersion {
            return snapshot.layouts
        }
        try AppStoragePaths.setAside(fileURL, fileManager: fm)
        AppLog.settings.error("Workspace layouts file unreadable or from a newer version; set aside and starting empty")
        return []
    }

    public func save(_ layouts: [WorkspaceLayout]) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let previous = FileManager.default.fileExists(atPath: fileURL.path) ? try Data(contentsOf: fileURL) : nil
        let oldVersion = previous.flatMap { try? JSONDecoder().decode(WorkspaceLayoutsSnapshot.self, from: $0) }?.schemaVersion
        let version = oldVersion == 2 || layouts.contains { $0.displaySlots != nil } ? 2 : 1
        let snapshot = WorkspaceLayoutsSnapshot(schemaVersion: version, layouts: layouts)
        if version == 2, oldVersion == 1, let previous {
            let backup = fileURL.appendingPathExtension("v1-backup")
            if !FileManager.default.fileExists(atPath: backup.path) { try previous.write(to: backup, options: .atomic) }
        }
        try encoder.encode(snapshot).write(to: fileURL, options: .atomic)
    }
}

public final class InMemoryWorkspaceLayoutStore: WorkspaceLayoutStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var layouts: [WorkspaceLayout]

    public init(initial: [WorkspaceLayout] = []) {
        self.layouts = initial
    }

    public func load() throws -> [WorkspaceLayout] {
        lock.withLock { layouts }
    }

    public func save(_ layouts: [WorkspaceLayout]) throws {
        lock.withLock { self.layouts = layouts }
    }
}

public actor WorkspaceLayoutService: AppModule {
    public let id: FeatureID = .workspaceLayouts
    private let registry: WindowRegistry
    private let actions: any WindowActionServiceProtocol
    private let store: any WorkspaceLayoutStoring
    private var savedLayouts: [WorkspaceLayout] = []
    private var isRunning = false
    private var generation = 0
    private let displays: DisplayRegistry?
    private let batch: VerifiedWindowPlacement?
    private let displayIdentity: @Sendable (DisplayID) -> String?

    public init(
        registry: WindowRegistry,
        actions: any WindowActionServiceProtocol,
        store: any WorkspaceLayoutStoring = InMemoryWorkspaceLayoutStore()
    ) {
        self.registry = registry
        self.actions = actions
        self.store = store
        self.displays = nil
        self.batch = nil
        self.displayIdentity = { _ in nil }
    }

    package init(registry: WindowRegistry, actions: any WindowActionServiceProtocol, store: any WorkspaceLayoutStoring,
                 displays: DisplayRegistry, batch: VerifiedWindowPlacement, displayIdentity: @escaping @Sendable (DisplayID) -> String?) {
        self.registry = registry; self.actions = actions; self.store = store
        self.displays = displays; self.batch = batch; self.displayIdentity = displayIdentity
    }

    public func start() async throws {
        guard !isRunning else { return }
        isRunning = true
        await registry.retain()
        do {
            savedLayouts = try store.load()
        } catch {
            savedLayouts = []
            AppLog.modules.error("Workspace layout store load failed")
        }
        AppLog.modules.info("Workspace layout service started")
    }

    public func stop() async {
        guard isRunning else { return }
        isRunning = false
        generation += 1
        await registry.release()
        AppLog.modules.info("Workspace layout service stopped")
    }

    public func layouts() -> [WorkspaceLayout] {
        savedLayouts
    }

    /// Window titles are private (PRIVACY.md) and are saved only when the user opts in. Without them, restore
    /// still matches by bundle ID.
    public func captureCurrentLayout(name: String, includeTitles: Bool = false) async -> WorkspaceLayout {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = trimmed.isEmpty ? "Untitled Layout" : trimmed
        guard isRunning else {
            AppLog.modules.info("Workspace layout capture ignored: module stopped")
            return WorkspaceLayout(name: resolvedName, frames: [])
        }
        let windows = await registry.snapshot()
        let frames = windows.map { window in
            SavedWindowFrame(
                bundleID: window.bundleID,
                title: includeTitles ? window.title : nil,
                frame: window.frame,
                displayID: window.displayID
            )
        }
        let layout = WorkspaceLayout(name: resolvedName, frames: frames)
        savedLayouts.append(layout)
        persist()
        return layout
    }

    public func restoreLayout(_ layout: WorkspaceLayout) async -> [WindowID: WindowActionResult] {
        guard isRunning, layout.displaySlots == nil else {
            AppLog.modules.info("Legacy workspace restore unavailable for this layout")
            return [:]
        }
        let currentWindows = await registry.snapshot()
        var matchedIDs: Set<WindowID> = []
        var assignments: [(frameIndex: Int, windowID: WindowID)] = []
        var unmatchedIndices: [Int] = []

        // Pass 1: exact bundleID + title match (or title-only when bundleID is nil).
        for (index, saved) in layout.frames.enumerated() {
            if let savedBundle = saved.bundleID {
                if let savedTitle = saved.title,
                   let match = currentWindows.first(where: { current in
                       !matchedIDs.contains(current.id) &&
                       current.bundleID == savedBundle &&
                       current.title == savedTitle
                   }) {
                    matchedIDs.insert(match.id)
                    assignments.append((index, match.id))
                } else {
                    unmatchedIndices.append(index)
                }
            } else if let savedTitle = saved.title,
                      let match = currentWindows.first(where: { current in
                          !matchedIDs.contains(current.id) &&
                          current.bundleID == nil &&
                          current.title == savedTitle
                      }) {
                matchedIDs.insert(match.id)
                assignments.append((index, match.id))
            }
        }

        // Pass 2: bundleID fallback for any remaining saved frames.
        for index in unmatchedIndices {
            let saved = layout.frames[index]
            guard let savedBundle = saved.bundleID else { continue }
            if let match = currentWindows.first(where: { current in
                !matchedIDs.contains(current.id) && current.bundleID == savedBundle
            }) {
                matchedIDs.insert(match.id)
                assignments.append((index, match.id))
            }
        }

        var results: [WindowID: WindowActionResult] = [:]
        for (index, windowID) in assignments {
            let saved = layout.frames[index]
            results[windowID] = await actions.perform(.setFrame(saved.frame), on: windowID)
        }
        return results
    }

    package func captureAdaptiveLayout(name: String, includeTitles: Bool) async throws {
        guard isRunning, let displays else { throw CocoaError(.userCancelled) }
        let revision = generation
        let windows = await registry.snapshot().filter { $0.pid != ProcessInfo.processInfo.processIdentifier }
        let screens = await displays.snapshot()
        guard isRunning, revision == generation, !Task.isCancelled else { throw CocoaError(.userCancelled) }
        let layout = AdaptiveWorkspacePlan.capture(name: name, windows: windows, displays: screens,
                                                   identities: identities(screens), includeTitles: includeTitles)
        guard !layout.frames.isEmpty else { throw CocoaError(.fileWriteInvalidFileName) }
        let updated = savedLayouts + [layout]
        try store.save(updated)
        savedLayouts = updated
    }

    package func preview(_ id: UUID, displayChoices: [UUID: WorkspaceDisplayChoice] = [:],
                         windowChoices: [Int: WindowID] = [:]) async -> WorkspaceRestorePreview? {
        guard isRunning, let displays, let layout = savedLayouts.first(where: { $0.id == id }) else { return nil }
        let revision = generation
        let windows = await registry.snapshot().filter { $0.pid != ProcessInfo.processInfo.processIdentifier }
        let screens = await displays.snapshot()
        guard isRunning, revision == generation, !Task.isCancelled else { return nil }
        return AdaptiveWorkspacePlan.preview(layout, windows: windows, displays: screens, identities: identities(screens),
                                             displayChoices: displayChoices, windowChoices: windowChoices)
    }

    package func apply(_ preview: WorkspaceRestorePreview) async -> PlacementReport? {
        guard isRunning, let batch, !preview.moves.isEmpty,
              savedLayouts.first(where: { $0.id == preview.layout.id }) == preview.layout else { return nil }
        let revision = generation
        guard let latest = await self.preview(preview.layout.id, displayChoices: preview.displayChoices,
                                              windowChoices: preview.windowChoices),
              latest.moves == preview.moves, VerifiedWindowPlacement.sameTopology(latest.displays, preview.displays) else { return nil }
        return await batch.apply(preview.moves, topology: preview.displays) { [weak self] in
            await self?.canContinue(revision, layout: preview.layout) == true
        }
    }

    private func canContinue(_ revision: Int, layout: WorkspaceLayout) -> Bool {
        isRunning && revision == generation && savedLayouts.first(where: { $0.id == layout.id }) == layout
    }

    private func identities(_ displays: [DisplayDescriptor]) -> [DisplayID: String] {
        Dictionary(displays.compactMap { screen in displayIdentity(screen.id).map { (screen.id, $0) } },
                   uniquingKeysWith: { first, _ in first })
    }

    public func renameLayout(id: UUID, name: String) {
        guard isRunning else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = savedLayouts.firstIndex(where: { $0.id == id }) else { return }
        savedLayouts[index].name = trimmed
        persist()
    }

    public func deleteLayout(id: UUID) {
        guard isRunning else { return }
        savedLayouts.removeAll { $0.id == id }
        persist()
    }

    private func persist() {
        do {
            try store.save(savedLayouts)
        } catch {
            AppLog.modules.error("Workspace layout store save failed")
        }
    }
}
