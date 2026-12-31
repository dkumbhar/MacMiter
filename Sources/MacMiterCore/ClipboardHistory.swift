import AppKit
import Foundation

public struct ClipboardItem: Identifiable, Equatable, Sendable, Codable {
    public let id: UUID
    public let text: String
    public let timestamp: Date
    public let characterCount: Int
    public var isPinned: Bool

    public init(id: UUID = UUID(), text: String, timestamp: Date = Date(), isPinned: Bool = false) {
        self.id = id
        self.text = text
        self.timestamp = timestamp
        self.characterCount = text.count
        self.isPinned = isPinned
    }

    /// Truncated preview snippet suitable for list display.
    public var previewSnippet: String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count > 120 {
            let index = trimmed.index(trimmed.startIndex, offsetBy: 120)
            return String(trimmed[..<index]) + "…"
        }
        return trimmed
    }

    /// Detected hex color (e.g. #FF5500) if the text matches a hex color pattern.
    public var detectedHexColor: String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("#"), (trimmed.count == 4 || trimmed.count == 7 || trimmed.count == 9) else { return nil }
        let hex = trimmed.dropFirst()
        guard hex.allSatisfy({ $0.isHexDigit }) else { return nil }
        return trimmed
    }
}

// MARK: - Persistence & Settings

public enum ClipboardRetention: String, Codable, CaseIterable, Sendable {
    case never, oneDay, sevenDays

    var interval: TimeInterval? {
        switch self {
        case .never: nil
        case .oneDay: 86_400
        case .sevenDays: 7 * 86_400
        }
    }
}

public struct ClipboardPrivacyStatus: Equatable, Sendable {
    public let pausedUntil: Date?
    public let ignoringNextCopy: Bool
    public let diskDeletionPending: Bool
    public let diskWriteFailed: Bool
}

public struct ClipboardSettings: Codable, Equatable, Sendable {
    // Additive field: version-1 files without retention decode to Never; older builds ignore the new key.
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var persistToDisk: Bool
    public var retention: ClipboardRetention

    public init(schemaVersion: Int = ClipboardSettings.currentSchemaVersion, persistToDisk: Bool = false,
                retention: ClipboardRetention = .never) {
        self.schemaVersion = schemaVersion
        self.persistToDisk = persistToDisk
        self.retention = retention
    }

    private enum CodingKeys: String, CodingKey { case schemaVersion, persistToDisk, retention }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try values.decode(Int.self, forKey: .schemaVersion)
        persistToDisk = try values.decode(Bool.self, forKey: .persistToDisk)
        retention = try values.decodeIfPresent(ClipboardRetention.self, forKey: .retention) ?? .never
    }

    public static let defaults = ClipboardSettings()
}

public protocol ClipboardSettingsStoring: Sendable {
    func load() throws -> ClipboardSettings
    func save(_ settings: ClipboardSettings) throws
}

public struct FileClipboardSettingsStore: ClipboardSettingsStoring {
    public let fileURL: URL

    public init(fileURL: URL) { self.fileURL = fileURL }

    /// `~/Library/Application Support/MacMiter/clipboard-settings.json`
    public static func standard() throws -> FileClipboardSettingsStore {
        return FileClipboardSettingsStore(fileURL: try AppStoragePaths.standardFile("clipboard-settings.json"))
    }

    public func load() throws -> ClipboardSettings {
        let fm = FileManager.default
        let aside = fileURL.appendingPathExtension("unreadable")
        guard fm.fileExists(atPath: fileURL.path) else {
            return fm.fileExists(atPath: aside.path) ? ClipboardSettings(persistToDisk: false) : .defaults
        }
        let data = try Data(contentsOf: fileURL)
        if let settings = try? JSONDecoder().decode(ClipboardSettings.self, from: data),
           settings.schemaVersion <= ClipboardSettings.currentSchemaVersion {
            return settings
        }
        try AppStoragePaths.setAside(fileURL, fileManager: fm)
        AppLog.settings.error("Clipboard settings unreadable or newer; disk persistence is off until explicitly set")
        return ClipboardSettings(persistToDisk: false)
    }

    public func save(_ settings: ClipboardSettings) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(settings).write(to: fileURL, options: .atomic)
    }
}

public final class InMemoryClipboardSettingsStore: ClipboardSettingsStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var settings: ClipboardSettings

    public init(_ settings: ClipboardSettings = .defaults) {
        self.settings = settings
    }

    public func load() throws -> ClipboardSettings {
        lock.withLock { settings }
    }

    public func save(_ newSettings: ClipboardSettings) throws {
        lock.withLock { settings = newSettings }
    }
}

public struct ClipboardHistorySnapshot: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var items: [ClipboardItem]

    public init(schemaVersion: Int = ClipboardHistorySnapshot.currentSchemaVersion, items: [ClipboardItem]) {
        self.schemaVersion = schemaVersion
        self.items = items
    }
}

public protocol ClipboardStoring: Sendable {
    func load() throws -> [ClipboardItem]
    func save(_ items: [ClipboardItem]) throws
    func clear() throws
}

public struct FileClipboardStore: ClipboardStoring {
    public let fileURL: URL

    public init(fileURL: URL) { self.fileURL = fileURL }

    /// `~/Library/Application Support/MacMiter/clipboard-history.json`
    public static func standard() throws -> FileClipboardStore {
        return FileClipboardStore(fileURL: try AppStoragePaths.standardFile("clipboard-history.json"))
    }

    public func load() throws -> [ClipboardItem] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else { return [] }
        let data = try Data(contentsOf: fileURL)
        if let snapshot = try? JSONDecoder().decode(ClipboardHistorySnapshot.self, from: data),
           snapshot.schemaVersion <= ClipboardHistorySnapshot.currentSchemaVersion {
            return snapshot.items
        }
        try AppStoragePaths.setAside(fileURL, fileManager: fm)
        AppLog.settings.error("Clipboard history file unreadable or from a newer version; set aside and starting empty")
        return []
    }

    public func save(_ items: [ClipboardItem]) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let snapshot = ClipboardHistorySnapshot(items: items)
        try encoder.encode(snapshot).write(to: fileURL, options: .atomic)
    }

    public func clear() throws {
        let fm = FileManager.default
        // Include the app's own recovery copy, but never touch system backups or the OS pasteboard.
        for url in [fileURL, fileURL.appendingPathExtension("unreadable")] {
            do { try fm.removeItem(at: url) }
            catch CocoaError.fileNoSuchFile { continue }
        }
    }
}

public final class InMemoryClipboardStore: ClipboardStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var storedItems: [ClipboardItem]

    public init(_ items: [ClipboardItem] = []) {
        self.storedItems = items
    }

    public var current: [ClipboardItem] {
        lock.withLock { storedItems }
    }

    public func load() throws -> [ClipboardItem] {
        lock.withLock { storedItems }
    }

    public func save(_ items: [ClipboardItem]) throws {
        lock.withLock { storedItems = items }
    }

    public func clear() throws {
        lock.withLock { storedItems = [] }
    }
}

public protocol PasteboardProviding: Sendable {
    var changeCount: Int { get }
    var types: [NSPasteboard.PasteboardType]? { get }
    func string(forType type: NSPasteboard.PasteboardType) -> String?
    func clearContents()
    func setString(_ string: String, forType type: NSPasteboard.PasteboardType)
    func declareTypes(_ types: [NSPasteboard.PasteboardType])
}

public final class SystemPasteboard: PasteboardProviding, @unchecked Sendable {
    private let pasteboard: NSPasteboard

    public init() { pasteboard = Self.serialized { NSPasteboard.general } }
    public init(pasteboard: NSPasteboard) { self.pasteboard = pasteboard }

    /// Keeps the native test boards isolated from the user's clipboard, including creation on the main thread.
    package static func withUniqueName() -> SystemPasteboard {
        serialized { SystemPasteboard(pasteboard: NSPasteboard.withUniqueName()) }
    }

    public var changeCount: Int { Self.serialized { pasteboard.changeCount } }
    public var types: [NSPasteboard.PasteboardType]? { Self.serialized { pasteboard.types } }
    public func string(forType type: NSPasteboard.PasteboardType) -> String? {
        Self.serialized { pasteboard.string(forType: type) }
    }
    public func clearContents() { Self.serialized { _ = pasteboard.clearContents() } }
    public func setString(_ string: String, forType type: NSPasteboard.PasteboardType) {
        Self.serialized { _ = pasteboard.setString(string, forType: type) }
    }
    public func declareTypes(_ types: [NSPasteboard.PasteboardType]) {
        Self.serialized { _ = pasteboard.declareTypes(types, owner: nil) }
    }

    // The service and tests call this adapter from different executors; keep AppKit type-cache access serialized.
    // NSPasteboard is thread-safe for these calls, so a private serial queue is enough. Hopping to the main
    // thread with `sync` would deadlock whenever the main thread waits on the clipboard actor.
    private static let access = DispatchQueue(label: "org.macmiter.pasteboard")
    private static let accessKey = DispatchSpecificKey<Bool>()
    private static let registerKey: Void = access.setSpecific(key: accessKey, value: true)

    /// Runs `body` on the pasteboard queue (or inline when already on it). Never on the main thread unless the
    /// caller is already there. `package` so tests can check where the work runs without blocking main.
    package static func serialized<Value>(_ body: () -> Value) -> Value {
        _ = registerKey
        if DispatchQueue.getSpecific(key: accessKey) == true { return body() }
        return access.sync(execute: body)
    }
}

public protocol ClipboardMonitoring: Sendable {
    func items() async -> [ClipboardItem]
    func clear() async
    func clearAll() async
    func copyToPasteboard(_ item: ClipboardItem) async
    func search(query: String) async -> [ClipboardItem]
}

public actor ClipboardHistoryService: ClipboardMonitoring, AppModule {
    public let id: FeatureID = .clipboardHistory
    private let maxCapacity: Int
    private let maxBytes: Int
    private var history: [ClipboardItem] = []
    private var lastChangeCount: Int = -1
    private var monitorTask: Task<Void, Never>?
    private var isStarted = false
    private let pasteboard: any PasteboardProviding
    private let store: any ClipboardStoring
    private let settingsStore: any ClipboardSettingsStoring
    private let profile: ProfileService?
    private var settings: ClipboardSettings
    private let now: @Sendable () -> Date
    private var pausedUntil: Date?
    private var ignoringNextCopy = false
    private var diskDeletionPending = false
    private var historyWriteFailed = false
    private var persistenceSettingWriteFailed = false
    private let broadcaster = EventBroadcaster<[ClipboardItem]>()

    /// Pasteboard types identifying sensitive / transient passwords that must NEVER be recorded into history.
    public static let sensitiveTypes: [NSPasteboard.PasteboardType] = [
        NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"),
        NSPasteboard.PasteboardType("org.nspasteboard.AutoGeneratedType"),
        NSPasteboard.PasteboardType("com.agilebits.onepassword"),
        NSPasteboard.PasteboardType("de.petermaurer.TransientPasteboardType"),
        NSPasteboard.PasteboardType("net.antelle.keeweb"),
        NSPasteboard.PasteboardType("com.lastpass.LastPass"),
        NSPasteboard.PasteboardType("com.bitwarden.desktop")
    ]

    public init(
        maxCapacity: Int = 50,
        maxBytes: Int = 512 * 1024,
        pasteboard: any PasteboardProviding = SystemPasteboard(),
        store: any ClipboardStoring = InMemoryClipboardStore(),
        settingsStore: any ClipboardSettingsStoring = InMemoryClipboardSettingsStore(),
        profile: ProfileService? = nil,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.maxCapacity = maxCapacity
        self.maxBytes = maxBytes
        self.pasteboard = pasteboard
        self.store = store
        self.settingsStore = settingsStore
        self.profile = profile
        self.now = now
        self.settings = (try? settingsStore.load()) ?? ClipboardSettings(persistToDisk: false)
    }

    public var isRunning: Bool { isStarted }

    public func isPersistToDiskEnabled() -> Bool {
        settings.persistToDisk
    }

    public func setPersistToDisk(_ enabled: Bool) {
        settings.persistToDisk = enabled
        do {
            try settingsStore.save(settings)
            persistenceSettingWriteFailed = false
        } catch {
            persistenceSettingWriteFailed = true
            AppLog.settings.error("Failed to save clipboard settings")
        }
        if enabled { persistIfEnabled() } else { deletePersistedHistory() }
        broadcaster.send(history)
    }

    public func privacyStatus() -> ClipboardPrivacyStatus {
        let activePause = pausedUntil.flatMap { $0 > now() ? $0 : nil }
        return ClipboardPrivacyStatus(pausedUntil: activePause, ignoringNextCopy: ignoringNextCopy,
                                      diskDeletionPending: diskDeletionPending,
                                      diskWriteFailed: historyWriteFailed || persistenceSettingWriteFailed)
    }

    public func pauseCapture() {
        pausedUntil = now().addingTimeInterval(15 * 60)
        lastChangeCount = pasteboard.changeCount
        broadcaster.send(history)
    }

    public func resumeCapture() {
        pausedUntil = nil
        lastChangeCount = pasteboard.changeCount
        broadcaster.send(history)
    }

    public func setIgnoreNextCopy(_ enabled: Bool) {
        if enabled { lastChangeCount = pasteboard.changeCount }
        ignoringNextCopy = enabled
        broadcaster.send(history)
    }

    public func retention() -> ClipboardRetention { settings.retention }

    public func setRetention(_ retention: ClipboardRetention) throws {
        var updated = settings
        updated.retention = retention
        try settingsStore.save(updated)
        settings = updated
        persistenceSettingWriteFailed = false
        pruneExpired()
        broadcaster.send(history)
    }

    public func start() async throws {
        guard !isStarted else { return }
        isStarted = true
        if !persistenceSettingWriteFailed {
            settings = (try? settingsStore.load()) ?? ClipboardSettings(persistToDisk: false)
        }
        if settings.persistToDisk && !diskDeletionPending {
            do {
                history = try store.load()
                enforceBounds()
            } catch {
                AppLog.settings.error("Failed to load clipboard history")
                history = []
            }
        }
        pruneExpired()
        lastChangeCount = pasteboard.changeCount
        monitorTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled, let self else { break }
                await self.monitorTick()
            }
        }
        if let profile {
            await profile.activate(.clipboardHistory)
        }
        broadcaster.send(history)
        AppLog.modules.info("Clipboard history service started")
    }

    public func stop() async {
        guard isStarted else { return }
        isStarted = false
        monitorTask?.cancel()
        monitorTask = nil
        if let profile {
            await profile.deactivate(.clipboardHistory)
        }
        AppLog.modules.info("Clipboard history service stopped")
    }

    private func monitorTick() {
        guard isStarted, !Task.isCancelled else { return }
        pollPasteboard()
    }

    public func pollPasteboard() {
        pruneExpired()
        let count = pasteboard.changeCount
        if let deadline = pausedUntil {
            // Reset the baseline even on the first tick after expiry. We can't know when that copy happened.
            lastChangeCount = count
            if now() >= deadline {
                pausedUntil = nil
                broadcaster.send(history)
            }
            return
        }
        guard count != lastChangeCount else { return }
        lastChangeCount = count
        if ignoringNextCopy {
            ignoringNextCopy = false
            broadcaster.send(history)
            return
        }

        // Check for sensitive or concealed markers from password managers
        if let types = pasteboard.types {
            for sensitive in Self.sensitiveTypes {
                if types.contains(sensitive) {
                    AppLog.modules.debug("Ignoring clipboard item marked sensitive")
                    return
                }
            }
        }

        // Marker and payload reads are separate AppKit calls. Only keep text from the same
        // observed clipboard revision whose markers were checked above.
        guard pasteboard.changeCount == count,
              let string = pasteboard.string(forType: .string),
              pasteboard.changeCount == count,
              !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }

        guard string.utf8.count <= maxBytes else {
            AppLog.modules.debug("Ignoring clipboard item exceeding byte limit")
            return
        }

        // Deduplicate consecutive copies: if existing item is identical, remove it before inserting at top
        var wasPinned = false
        if let existingIndex = history.firstIndex(where: { $0.text == string }) {
            wasPinned = history[existingIndex].isPinned
            history.remove(at: existingIndex)
        }

        let item = ClipboardItem(text: string, timestamp: now(), isPinned: wasPinned)
        history.insert(item, at: 0)

        enforceBounds()
        persistIfEnabled()
        broadcaster.send(history)
    }

    public func items() -> [ClipboardItem] {
        history
    }

    public func updates() -> AsyncStream<[ClipboardItem]> {
        broadcaster.stream()
    }

    public func togglePin(id: UUID) {
        guard let index = history.firstIndex(where: { $0.id == id }) else { return }
        history[index].isPinned.toggle()
        persistIfEnabled()
        broadcaster.send(history)
    }

    public func clear() {
        // Preserves pinned items, clears unpinned history
        history.removeAll(where: { !$0.isPinned })
        persistIfEnabled()
        broadcaster.send(history)
    }

    public func clearAll() {
        history.removeAll()
        lastChangeCount = pasteboard.changeCount
        deletePersistedHistory()
        broadcaster.send(history)
    }

    public func retryHistoryDeletion() {
        guard diskDeletionPending else { return }
        deletePersistedHistory()
        broadcaster.send(history)
    }

    private func deletePersistedHistory() {
        do {
            try store.clear()
            diskDeletionPending = false
            historyWriteFailed = false
        } catch {
            diskDeletionPending = true
            AppLog.settings.error("Failed to clear persisted clipboard history")
        }
    }

    private func pruneExpired() {
        guard let interval = settings.retention.interval else { return }
        let cutoff = now().addingTimeInterval(-interval)
        let count = history.count
        history.removeAll { !$0.isPinned && $0.timestamp <= cutoff }
        guard history.count != count else { return }
        persistIfEnabled()
        broadcaster.send(history)
    }

    public func copyToPasteboard(_ item: ClipboardItem) {
        pasteboard.clearContents()
        pasteboard.setString(item.text, forType: .string)
        lastChangeCount = pasteboard.changeCount
    }

    public func search(query: String) -> [ClipboardItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return history }
        return history.filter { $0.text.localizedCaseInsensitiveContains(trimmed) }
    }

    private func enforceBounds() {
        while history.count > maxCapacity {
            if let unpinnedIndex = history.lastIndex(where: { !$0.isPinned }) {
                history.remove(at: unpinnedIndex)
            } else {
                history.removeLast()
            }
        }
        while totalBytes() > maxBytes, !history.isEmpty {
            if let unpinnedIndex = history.lastIndex(where: { !$0.isPinned }) {
                history.remove(at: unpinnedIndex)
            } else {
                history.removeLast()
            }
        }
    }

    private func totalBytes() -> Int {
        history.reduce(0) { $0 + $1.text.utf8.count }
    }

    private func persistIfEnabled() {
        guard settings.persistToDisk, !diskDeletionPending else { return }
        do {
            try store.save(history)
            historyWriteFailed = false
        } catch {
            historyWriteFailed = true
            AppLog.settings.error("Failed to save clipboard history")
        }
    }
}
