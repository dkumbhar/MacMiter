import AppKit
@testable import MacMiterCore
import Testing

@Suite struct ClipboardHistoryTests {
    @Test func recordsCopiedTextAndUpdatesHistory() async throws {
        let pb = SystemPasteboard.withUniqueName()
        let service = ClipboardHistoryService(maxCapacity: 10, pasteboard: pb)

        #expect(await service.items().isEmpty)

        pb.clearContents()
        let sample = "Hello MacMiter"
        pb.setString(sample, forType: .string)
        await service.pollPasteboard()

        let items = await service.items()
        #expect(items.count == 1)
        #expect(items.first?.text == sample)
        #expect(items.first?.characterCount == sample.count)
        #expect(items.first?.previewSnippet == sample)
    }

    @Test func deduplicatesConsecutiveIdenticalCopies() async throws {
        let pb = SystemPasteboard.withUniqueName()
        let service = ClipboardHistoryService(maxCapacity: 10, pasteboard: pb)

        pb.clearContents()
        pb.setString("First Item", forType: .string)
        await service.pollPasteboard()

        pb.clearContents()
        pb.setString("Second Item", forType: .string)
        await service.pollPasteboard()

        pb.clearContents()
        pb.setString("First Item", forType: .string)
        await service.pollPasteboard()

        let items = await service.items()
        #expect(items.count == 2)
        #expect(items.first?.text == "First Item")
        #expect(items.last?.text == "Second Item")
    }

    @Test func excludesSensitivePasswordManagerItems() async throws {
        let pb = SystemPasteboard.withUniqueName()
        let service = ClipboardHistoryService(maxCapacity: 10, pasteboard: pb)

        // Simulate password manager copying a secret with concealed marker
        pb.clearContents()
        let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
        pb.declareTypes([.string, concealedType])
        pb.setString("SuperSecretPassword123", forType: .string)
        pb.setString("1", forType: concealedType)

        await service.pollPasteboard()

        let items = await service.items()
        #expect(items.isEmpty)
    }

    @Test func evictsOldestWhenReachingCapacity() async throws {
        let pb = SystemPasteboard.withUniqueName()
        let service = ClipboardHistoryService(maxCapacity: 3, pasteboard: pb)

        for i in 1...5 {
            pb.clearContents()
            pb.setString("Item \(i)", forType: .string)
            await service.pollPasteboard()
        }

        let items = await service.items()
        #expect(items.count == 3)
        #expect(items.map(\.text) == ["Item 5", "Item 4", "Item 3"])
    }

    @Test func searchFiltersByCaseInsensitiveSubstring() async throws {
        let pb = SystemPasteboard.withUniqueName()
        let service = ClipboardHistoryService(maxCapacity: 10, pasteboard: pb)

        pb.clearContents()
        pb.setString("Swift programming", forType: .string)
        await service.pollPasteboard()

        pb.clearContents()
        pb.setString("Rust language", forType: .string)
        await service.pollPasteboard()

        let searchSwift = await service.search(query: "SWIFT")
        #expect(searchSwift.count == 1)
        #expect(searchSwift.first?.text == "Swift programming")

        let searchNone = await service.search(query: "Python")
        #expect(searchNone.isEmpty)
    }

    @Test func clearRemovesAllItems() async throws {
        let pb = SystemPasteboard.withUniqueName()
        let service = ClipboardHistoryService(maxCapacity: 10, pasteboard: pb)

        pb.clearContents()
        pb.setString("Some text", forType: .string)
        await service.pollPasteboard()

        #expect(await service.items().count == 1)

        await service.clear()
        #expect(await service.items().isEmpty)
    }

    @Test func copyToPasteboardPutsTextBack() async throws {
        let pb = SystemPasteboard.withUniqueName()
        let service = ClipboardHistoryService(maxCapacity: 10, pasteboard: pb)

        let item = ClipboardItem(text: "Restored item")
        await service.copyToPasteboard(item)

        #expect(pb.string(forType: .string) == "Restored item")
    }

    @Test func lifecycleStartAndStop() async throws {
        let pb = SystemPasteboard.withUniqueName()
        let service = ClipboardHistoryService(maxCapacity: 10, pasteboard: pb)

        try await service.start()
        try await service.start() // idempotent
        await service.stop()
        await service.stop() // idempotent
    }

    @Test func persistsAcrossServiceRestartsWhenEnabled() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = FileClipboardStore(fileURL: dir.appendingPathComponent("clipboard-history.json"))
        let settingsStore = FileClipboardSettingsStore(fileURL: dir.appendingPathComponent("clipboard-settings.json"))
        let pb = SystemPasteboard.withUniqueName()

        let first = ClipboardHistoryService(maxCapacity: 10, pasteboard: pb, store: store, settingsStore: settingsStore)
        try await first.start()
        await first.setPersistToDisk(true)
        pb.clearContents()
        pb.setString("Persisted snippet", forType: .string)
        await first.pollPasteboard()
        await first.stop()

        let second = ClipboardHistoryService(maxCapacity: 10, pasteboard: pb, store: store, settingsStore: settingsStore)
        try await second.start()
        let items = await second.items()
        #expect(items.count == 1)
        #expect(items.first?.text == "Persisted snippet")
        await second.stop()
    }

    @Test func optOutDeletesPersistedHistoryAndStopsPersisting() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }

        let historyURL = dir.appendingPathComponent("clipboard-history.json")
        let store = FileClipboardStore(fileURL: historyURL)
        let settingsStore = FileClipboardSettingsStore(fileURL: dir.appendingPathComponent("clipboard-settings.json"))
        let pb = SystemPasteboard.withUniqueName()

        let service = ClipboardHistoryService(maxCapacity: 10, pasteboard: pb, store: store, settingsStore: settingsStore)
        try await service.start()
        await service.setPersistToDisk(true)
        pb.clearContents()
        pb.setString("Before opt-out", forType: .string)
        await service.pollPasteboard()
        #expect(FileManager.default.fileExists(atPath: historyURL.path))

        await service.setPersistToDisk(false)
        #expect(await !service.isPersistToDiskEnabled())
        #expect(!FileManager.default.fileExists(atPath: historyURL.path))

        pb.clearContents()
        pb.setString("After opt-out", forType: .string)
        await service.pollPasteboard()
        #expect(!FileManager.default.fileExists(atPath: historyURL.path))
        await service.stop()
    }

    @Test func corruptOrNewerSchemaHistoryFileIsSetAsideAsUnreadable() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let historyURL = dir.appendingPathComponent("clipboard-history.json")
        let unreadableURL = historyURL.appendingPathExtension("unreadable")
        let store = FileClipboardStore(fileURL: historyURL)

        // Corrupt JSON
        try Data("not json".utf8).write(to: historyURL)
        #expect(try store.load().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: historyURL.path))
        #expect(FileManager.default.fileExists(atPath: unreadableURL.path))

        // Newer schema version
        let futureSnapshot = ClipboardHistorySnapshot(schemaVersion: 99, items: [ClipboardItem(text: "Future")])
        try JSONEncoder().encode(futureSnapshot).write(to: historyURL)
        #expect(try store.load().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: historyURL.path))
        #expect(FileManager.default.fileExists(atPath: unreadableURL.path))
    }

    @Test func sensitiveItemsAreNeverPersistedToDisk() async throws {
        let store = InMemoryClipboardStore()
        let pb = SystemPasteboard.withUniqueName()
        let service = ClipboardHistoryService(maxCapacity: 10, pasteboard: pb, store: store,
                                              settingsStore: InMemoryClipboardSettingsStore(.init(persistToDisk: true)))
        try await service.start()

        pb.clearContents()
        let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
        pb.declareTypes([.string, concealedType])
        pb.setString("SecretToken999", forType: .string)
        pb.setString("1", forType: concealedType)
        await service.pollPasteboard()

        #expect(await service.items().isEmpty)
        #expect(store.current.isEmpty)
        await service.stop()
    }

    @Test func enforcesMaxBytesCapEvictingOldestUnpinned() async throws {
        let pb = SystemPasteboard.withUniqueName()
        let service = ClipboardHistoryService(maxCapacity: 10, maxBytes: 20, pasteboard: pb)

        pb.clearContents()
        pb.setString("1234567890", forType: .string) // 10 bytes
        await service.pollPasteboard()
        let pinnedID = try #require(await service.items().first?.id)
        await service.togglePin(id: pinnedID)

        pb.clearContents()
        pb.setString("abcdefghij", forType: .string) // 10 bytes -> total 20
        await service.pollPasteboard()
        #expect(await service.items().count == 2)

        pb.clearContents()
        pb.setString("klmnopqrst", forType: .string) // 10 bytes -> would be 30, evicts oldest unpinned ("abcdefghij")
        await service.pollPasteboard()

        let texts = await service.items().map(\.text)
        #expect(texts == ["klmnopqrst", "1234567890"])

        // Single item larger than maxBytes is ignored
        pb.clearContents()
        pb.setString(String(repeating: "x", count: 25), forType: .string)
        await service.pollPasteboard()
        #expect(await service.items().map(\.text) == ["klmnopqrst", "1234567890"])
    }

    @Test func clearPreservesPinnedAndClearAllEmptiesDisk() async throws {
        let store = InMemoryClipboardStore()
        let pb = SystemPasteboard.withUniqueName()
        let service = ClipboardHistoryService(maxCapacity: 10, pasteboard: pb, store: store,
                                              settingsStore: InMemoryClipboardSettingsStore(.init(persistToDisk: true)))

        pb.clearContents()
        pb.setString("Pinned item", forType: .string)
        await service.pollPasteboard()
        let pinnedID = try #require(await service.items().first?.id)
        await service.togglePin(id: pinnedID)

        pb.clearContents()
        pb.setString("Transient item", forType: .string)
        await service.pollPasteboard()

        await service.clear()
        #expect(await service.items().map(\.text) == ["Pinned item"])
        #expect(store.current.map(\.text) == ["Pinned item"])

        await service.clearAll()
        #expect(await service.items().isEmpty)
        #expect(store.current.isEmpty)
    }

    @Test func hotkeyRegistrationFollowsClipboardModuleLifecycle() async throws {
        let backend = FakeHotKeyBackend()
        let shortcuts = ShortcutService(backend: backend)
        let profile = ProfileService(shortcuts: shortcuts, store: InMemoryProfileStore())
        await profile.load()

        let pb = SystemPasteboard.withUniqueName()
        let service = ClipboardHistoryService(maxCapacity: 10, pasteboard: pb, profile: profile)

        #expect(backend.activeCount == 0)
        try await service.start()
        #expect(backend.activeCount == 1)
        let expectedChord = ProfileCatalog.bindings(for: .nativeMacPlus).first { $0.id == .clipboardToggle }!.chord
        #expect(backend.activeChords == [expectedChord])

        await service.stop()
        #expect(backend.activeCount == 0)
    }

    @Test func detectedHexColorSupports3And6And8Digits() {
        #expect(ClipboardItem(text: "#F0A").detectedHexColor == "#F0A")
        #expect(ClipboardItem(text: "#FF5500").detectedHexColor == "#FF5500")
        #expect(ClipboardItem(text: "#FF550080").detectedHexColor == "#FF550080")
        #expect(ClipboardItem(text: "#12345").detectedHexColor == nil)
        #expect(ClipboardItem(text: "hello").detectedHexColor == nil)
    }

    @Test func parallelNativeBoardsKeepIndependentTypesAndContents() async {
        await withTaskGroup(of: Bool.self) { group in
            for index in 0..<16 {
                group.addTask {
                    let board = SystemPasteboard.withUniqueName()
                    board.declareTypes([.string])
                    board.setString("Test \(index)", forType: .string)
                    return board.types?.contains(.string) == true && board.string(forType: .string) == "Test \(index)"
                }
            }
            for await result in group { #expect(result) }
        }
    }

}
