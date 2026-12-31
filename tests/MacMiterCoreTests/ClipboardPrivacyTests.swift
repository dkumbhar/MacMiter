import AppKit
import Foundation
import Testing
@testable import MacMiterCore

private final class PrivacyClock: @unchecked Sendable {
    private let lock = NSLock()
    private var time = Date(timeIntervalSince1970: 1_000_000)
    func now() -> Date { lock.withLock { time } }
    func advance(_ seconds: TimeInterval) { lock.withLock { time.addTimeInterval(seconds) } }
}

private final class ObservedPasteboard: PasteboardProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    private var value: String?
    private var reads = 0
    private var changeOnNextRead: String?
    var changeCount: Int { lock.withLock { count } }
    var payloadReads: Int { lock.withLock { reads } }
    var types: [NSPasteboard.PasteboardType]? { lock.withLock { reads += 1; return [.string] } }
    func replaceDuringNextPayloadRead(with text: String) { lock.withLock { changeOnNextRead = text } }
    func string(forType type: NSPasteboard.PasteboardType) -> String? {
        lock.withLock {
            reads += 1
            if let replacement = changeOnNextRead {
                value = replacement
                count += 1
                changeOnNextRead = nil
            }
            return value
        }
    }
    func clearContents() { lock.withLock { count += 1; value = nil } }
    func setString(_ string: String, forType type: NSPasteboard.PasteboardType) { lock.withLock { count += 1; value = string } }
    func declareTypes(_ types: [NSPasteboard.PasteboardType]) {}
}

private final class RecoverableClipboardStore: ClipboardStoring, @unchecked Sendable {
    private let backing = InMemoryClipboardStore([ClipboardItem(text: "Stored", isPinned: true)])
    private let lock = NSLock()
    private var fail = true
    func allowClear() { lock.withLock { fail = false } }
    func load() throws -> [ClipboardItem] { try backing.load() }
    func save(_ items: [ClipboardItem]) throws { try backing.save(items) }
    func clear() throws {
        if lock.withLock({ fail }) { throw CocoaError(.fileWriteNoPermission) }
        try backing.clear()
    }
}

private struct UnwritableClipboardSettings: ClipboardSettingsStoring {
    func load() throws -> ClipboardSettings { .init(persistToDisk: true) }
    func save(_ settings: ClipboardSettings) throws { throw CocoaError(.fileWriteNoPermission) }
}

@Suite struct ClipboardPrivacyTests {
    @Test func newInstallKeepsClipsInMemoryUntilUserOptsIn() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let settingsURL = dir.appending(path: "clipboard-settings.json")
        let historyURL = dir.appending(path: "clipboard-history.json")
        let settings = FileClipboardSettingsStore(fileURL: settingsURL)
        let store = FileClipboardStore(fileURL: historyURL)
        let pasteboard = ObservedPasteboard()
        let history = ClipboardHistoryService(pasteboard: pasteboard, store: store, settingsStore: settings)
        try await history.start()
        #expect(!ClipboardSettings().persistToDisk)
        #expect(await !history.isPersistToDiskEnabled())
        pasteboard.setString("Session item", forType: .string)
        await history.pollPasteboard()
        #expect(await history.items().map(\.text) == ["Session item"])
        #expect(!FileManager.default.fileExists(atPath: historyURL.path))
        await history.setPersistToDisk(true)
        #expect(try settings.load().persistToDisk)
        #expect(try store.load().map(\.text) == ["Session item"])
        await history.stop()
    }

    @Test func legacyFileWithoutAnExplicitPreferenceIsNotLoadedOrDeleted() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let settings = FileClipboardSettingsStore(fileURL: dir.appending(path: "clipboard-settings.json"))
        let store = FileClipboardStore(fileURL: dir.appending(path: "clipboard-history.json"))
        let legacy = ClipboardItem(text: "Older item")
        try store.save([legacy])
        let history = ClipboardHistoryService(pasteboard: ObservedPasteboard(), store: store, settingsStore: settings)
        try await history.start()
        #expect(await !history.isPersistToDiskEnabled())
        #expect(await history.items().isEmpty)
        #expect(try store.load() == [legacy])
        await history.stop()
    }

    @Test func discardsPayloadIfClipboardChangesAfterCheckingMarkers() async throws {
        let pasteboard = ObservedPasteboard()
        let store = InMemoryClipboardStore()
        let history = ClipboardHistoryService(pasteboard: pasteboard, store: store,
                                              settingsStore: InMemoryClipboardSettingsStore(.init(persistToDisk: true)))
        try await history.start()
        pasteboard.setString("Checked item", forType: .string)
        pasteboard.replaceDuringNextPayloadRead(with: "Different item with unverified markers")
        await history.pollPasteboard()
        #expect(await history.items().isEmpty)
        #expect(store.current.isEmpty)
        await history.stop()
    }

    @Test func pausedClipboardDoesNotReadPayloadOrBackfillAtExpiry() async throws {
        let clock = PrivacyClock()
        let pasteboard = ObservedPasteboard()
        let history = ClipboardHistoryService(pasteboard: pasteboard, now: clock.now)
        try await history.start()
        await history.pauseCapture()
        pasteboard.setString("Paused", forType: .string)
        await history.pollPasteboard()
        #expect(pasteboard.payloadReads == 0)
        await history.stop()
        try await history.start()
        #expect(await history.privacyStatus().pausedUntil != nil)
        clock.advance(900)
        pasteboard.setString("Unobserved during pause", forType: .string)
        await history.pollPasteboard()
        #expect(pasteboard.payloadReads == 0)
        pasteboard.setString("After pause", forType: .string)
        await history.pollPasteboard()
        #expect(await history.items().map(\.text) == ["After pause"])
        await history.stop()
    }

    @Test func ignoreNextSkipsExactlyOneObservedExternalChange() async {
        let pasteboard = ObservedPasteboard()
        let history = ClipboardHistoryService(pasteboard: pasteboard)
        await history.setIgnoreNextCopy(true)
        await history.copyToPasteboard(ClipboardItem(text: "MacMiter copy-back"))
        await history.pollPasteboard()
        #expect(await history.privacyStatus().ignoringNextCopy)
        pasteboard.setString("Ignored", forType: .string)
        await history.pollPasteboard()
        #expect(!((await history.privacyStatus()).ignoringNextCopy))
        #expect(pasteboard.payloadReads == 0)
        pasteboard.setString("Captured", forType: .string)
        await history.pollPasteboard()
        #expect(await history.items().map(\.text) == ["Captured"])
    }

    @Test func existingSettingsDefaultToNeverAndRetentionPrunesOnlyUnpinned() async throws {
        let data = Data(#"{"schemaVersion":1,"persistToDisk":true}"#.utf8)
        let old = try JSONDecoder().decode(ClipboardSettings.self, from: data)
        #expect(old.retention == .never)
        let clock = PrivacyClock()
        let past = clock.now().addingTimeInterval(-86_400)
        let store = InMemoryClipboardStore([
            ClipboardItem(text: "Old", timestamp: past), ClipboardItem(text: "Pinned", timestamp: past, isPinned: true),
            ClipboardItem(text: "New", timestamp: clock.now()),
        ])
        let settings = InMemoryClipboardSettingsStore(old)
        let history = ClipboardHistoryService(pasteboard: ObservedPasteboard(), store: store, settingsStore: settings, now: clock.now)
        try await history.start()
        try await history.setRetention(.oneDay)
        #expect(await history.items().map(\.text) == ["Pinned", "New"])
        #expect(store.current.map(\.text) == ["Pinned", "New"])
        #expect(try settings.load().retention == .oneDay)
        await history.stop()
    }

    @Test func clearFailureSuppressesDiskReloadAndCanBeRetried() async throws {
        let store = RecoverableClipboardStore()
        let pasteboard = ObservedPasteboard()
        let history = ClipboardHistoryService(pasteboard: pasteboard, store: store,
                                              settingsStore: InMemoryClipboardSettingsStore(.init(persistToDisk: true)))
        try await history.start()
        #expect(await history.items().count == 1)
        await history.clearAll()
        #expect(await history.privacyStatus().diskDeletionPending)
        #expect(await history.items().isEmpty)
        #expect(pasteboard.changeCount == 0)
        await history.stop()
        try await history.start()
        #expect(await history.items().isEmpty)
        store.allowClear()
        await history.clearAll()
        #expect(!((await history.privacyStatus()).diskDeletionPending))
        #expect(try store.load().isEmpty)
        await history.stop()
    }

    @Test func diskClearAlsoRemovesMacMiterRecoveryCopyAndIsIdempotent() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let recovery = file.appendingPathExtension("unreadable")
        defer { try? FileManager.default.removeItem(at: file); try? FileManager.default.removeItem(at: recovery) }
        let store = FileClipboardStore(fileURL: file)
        try store.save([ClipboardItem(text: "Stored")])
        try Data("previous recovery".utf8).write(to: recovery)
        try store.clear()
        try store.clear()
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(!FileManager.default.fileExists(atPath: recovery.path))
    }


    @Test func failedOptOutSaveRemainsOffWhenModuleRestarts() async throws {
        let history = ClipboardHistoryService(pasteboard: ObservedPasteboard(), settingsStore: UnwritableClipboardSettings())
        try await history.start()
        await history.setPersistToDisk(false)
        #expect(await history.privacyStatus().diskWriteFailed)
        await history.stop()
        try await history.start()
        #expect(!(await history.isPersistToDiskEnabled()))
        await history.stop()
    }

    @Test func corruptPreferencesFailClosedInsteadOfEnablingPersistence() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let recovery = file.appendingPathExtension("unreadable")
        defer { try? FileManager.default.removeItem(at: file); try? FileManager.default.removeItem(at: recovery) }
        try Data("unreadable settings".utf8).write(to: file)
        #expect(try !FileClipboardSettingsStore(fileURL: file).load().persistToDisk)
        #expect(FileManager.default.fileExists(atPath: recovery.path))
        #expect(try !FileClipboardSettingsStore(fileURL: file).load().persistToDisk)
    }

}

@Suite struct SystemPasteboardThreadingTests {
    /// The old adapter used `DispatchQueue.main.sync`, so pasteboard work requested from a background thread ran
    /// on the main thread and deadlocked whenever main waited on the clipboard actor. This checks where the work
    /// runs instead of blocking the main thread, which would stall every other test in the run.
    @Test func workRequestedOffTheMainThreadNeverRunsOnIt() async {
        let ranOnMain = await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                continuation.resume(returning: SystemPasteboard.serialized { Thread.isMainThread })
            }
        }
        #expect(!ranOnMain)
    }

    @Test func nestedCallsOnThePasteboardQueueDoNotDeadlock() async {
        let value = await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                continuation.resume(returning: SystemPasteboard.serialized { SystemPasteboard.serialized { 42 } })
            }
        }
        #expect(value == 42)
    }

    @Test func aRealBoardIsReadableFromABackgroundThread() async {
        let pasteboard = SystemPasteboard.withUniqueName()
        pasteboard.clearContents()
        pasteboard.setString("macmiter-test", forType: .string)
        let read = await withCheckedContinuation { continuation in
            DispatchQueue.global().async { continuation.resume(returning: pasteboard.string(forType: .string)) }
        }
        #expect(read == "macmiter-test")
    }
}
