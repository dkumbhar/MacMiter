import CoreGraphics
import Foundation
@testable import MacMiterCore
import Testing

private final class RecordingActionService: WindowActionServiceProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [(WindowAction, WindowID)] = []
    private let delegate: (any WindowActionServiceProtocol)?

    init(delegate: (any WindowActionServiceProtocol)? = nil) {
        self.delegate = delegate
    }

    var calls: [(WindowAction, WindowID)] {
        lock.withLock { recorded }
    }

    func perform(_ action: WindowAction, on id: WindowID) async -> WindowActionResult {
        lock.withLock { recorded.append((action, id)) }
        if let delegate {
            return await delegate.perform(action, on: id)
        }
        return .success
    }
}

@Suite struct WorkspaceLayoutServiceTests {
    private func tempFileURL(_ name: String) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("MacMiterLayoutTests-\(UUID().uuidString)")
            .appendingPathComponent(name)
    }

    @Test func capturesCurrentWindowFramesIntoNamedLayout() async throws {
        let f = await WindowFixture()
        let app = AppInfo(pid: 100, bundleID: "com.apple.dt.Xcode")
        f.source.setApps([app])
        f.source.setWindows(100, [
            RawWindow(token: WindowToken(pid: 100, serial: 1), title: "Xcode", frame: CGRect(x: 0, y: 0, width: 800, height: 600), isMinimized: false, isEligible: true, capabilities: [.move, .resize]),
            RawWindow(token: WindowToken(pid: 100, serial: 2), title: "Safari", frame: CGRect(x: 800, y: 0, width: 640, height: 600), isMinimized: false, isEligible: true, capabilities: [.move, .resize]),
        ])

        let mutator = FakeWindowMutator()
        let actions = WindowActionService(registry: f.registry, displays: f.displays, permissions: f.permissions, mutator: mutator)
        let store = InMemoryWorkspaceLayoutStore()
        let service = WorkspaceLayoutService(registry: f.registry, actions: actions, store: store)
        try await service.start()

        let layout = await service.captureCurrentLayout(name: "  Dev Setup  ", includeTitles: true)
        #expect(layout.name == "Dev Setup")
        #expect(layout.frames.count == 2)
        #expect(layout.frames.map(\.title) == ["Xcode", "Safari"])

        let allLayouts = await service.layouts()
        #expect(allLayouts.count == 1)
        #expect(allLayouts.first?.id == layout.id)

        await service.stop()
    }

    @Test func restoreLayoutRoutesThroughWindowActionServiceAndClampsOffscreenDisplayFrames() async throws {
        let f = await WindowFixture()
        let app = AppInfo(pid: 100, bundleID: "com.apple.dt.Xcode")
        f.source.setApps([app])
        f.source.setWindows(100, [
            RawWindow(token: WindowToken(pid: 100, serial: 1), title: "Xcode", frame: CGRect(x: 100, y: 100, width: 400, height: 300), isMinimized: false, isEligible: true, capabilities: [.move, .resize]),
        ])

        // Saved frame was on an unplugged external monitor at x: 5000; nearest display (display 2) visible frame is (1440, 25, 2560, 1415).
        let unpluggedFrame = CGRect(x: 5000, y: 100, width: 800, height: 600)
        let savedFrame = SavedWindowFrame(bundleID: "com.apple.dt.Xcode", title: "Xcode", frame: unpluggedFrame, displayID: 99)
        let layout = WorkspaceLayout(name: "External Monitor", frames: [savedFrame])

        let mutator = FakeWindowMutator()
        let realActions = WindowActionService(registry: f.registry, displays: f.displays, permissions: f.permissions, mutator: mutator)
        let spyActions = RecordingActionService(delegate: realActions)
        let service = WorkspaceLayoutService(registry: f.registry, actions: spyActions)
        try await service.start()

        let results = await service.restoreLayout(layout)
        #expect(results.count == 1)
        #expect(results.values.first == .success)

        // Routed via WindowActionServiceProtocol.perform(.setFrame(...))
        #expect(spyActions.calls.count == 1)
        #expect(spyActions.calls.first?.0 == .setFrame(unpluggedFrame))

        // Clamped onto nearest available display visibleFrame (1440, 25, 2560, 1415)
        let setFrames = mutator.calls.compactMap { call -> CGRect? in
            if case .setFrame(let r, _) = call { return r } else { return nil }
        }
        #expect(setFrames == [CGRect(x: 3200, y: 100, width: 800, height: 600)])

        await service.stop()
    }

    @Test func restoreLayoutPreventsDuplicateMatchesAndPrefersExactTitle() async throws {
        let f = await WindowFixture()
        let app = AppInfo(pid: 100, bundleID: "com.apple.Safari")
        f.source.setApps([app])
        f.source.setWindows(100, [
            RawWindow(token: WindowToken(pid: 100, serial: 1), title: "Docs", frame: CGRect(x: 0, y: 25, width: 500, height: 500), isMinimized: false, isEligible: true, capabilities: [.move, .resize]),
            RawWindow(token: WindowToken(pid: 100, serial: 2), title: "Inbox", frame: CGRect(x: 500, y: 25, width: 500, height: 500), isMinimized: false, isEligible: true, capabilities: [.move, .resize]),
        ])

        // First saved frame has a stale title ("Old Tab") so it should fall back to bundleID,
        // while the second saved frame has exact title "Docs" and must win the "Docs" window.
        let frame1 = CGRect(x: 720, y: 25, width: 720, height: 875)
        let frame2 = CGRect(x: 0, y: 25, width: 720, height: 875)
        let layout = WorkspaceLayout(name: "Two Safari", frames: [
            SavedWindowFrame(bundleID: "com.apple.Safari", title: "Old Tab", frame: frame1, displayID: 1),
            SavedWindowFrame(bundleID: "com.apple.Safari", title: "Docs", frame: frame2, displayID: 1),
        ])

        let mutator = FakeWindowMutator()
        let actions = WindowActionService(registry: f.registry, displays: f.displays, permissions: f.permissions, mutator: mutator)
        let service = WorkspaceLayoutService(registry: f.registry, actions: actions)
        try await service.start()

        let results = await service.restoreLayout(layout)
        #expect(results.count == 2)
        #expect(results.values.allSatisfy { $0 == .success })

        // Both distinct tokens must be moved once each, with "Docs" (serial 1) receiving frame2 and "Inbox" (serial 2) receiving frame1.
        let movedBySerial = Dictionary(uniqueKeysWithValues: mutator.calls.compactMap { call -> (UInt64, CGRect)? in
            if case .setFrame(let rect, let token) = call { return (token.serial, rect) }
            return nil
        })
        #expect(movedBySerial[1] == frame2)
        #expect(movedBySerial[2] == frame1)

        await service.stop()
    }

    @Test func renameAndDeletePersistAndBlankRenameIsIgnored() async throws {
        let url = tempFileURL("layouts.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        let f = await WindowFixture()
        let mutator = FakeWindowMutator()
        let actions = WindowActionService(registry: f.registry, displays: f.displays, permissions: f.permissions, mutator: mutator)
        let store = FileWorkspaceLayoutStore(fileURL: url)
        let service = WorkspaceLayoutService(registry: f.registry, actions: actions, store: store)
        try await service.start()

        let layout = await service.captureCurrentLayout(name: "Initial", includeTitles: false)
        await service.renameLayout(id: layout.id, name: "   ")
        #expect(await service.layouts().first?.name == "Initial")

        await service.renameLayout(id: layout.id, name: "  Renamed Setup  ")
        #expect(await service.layouts().first?.name == "Renamed Setup")
        await service.stop()

        // Reload in a fresh service instance to verify disk persistence
        let service2 = WorkspaceLayoutService(registry: f.registry, actions: actions, store: store)
        try await service2.start()
        #expect(await service2.layouts().map(\.name) == ["Renamed Setup"])

        await service2.deleteLayout(id: layout.id)
        #expect(await service2.layouts().isEmpty)
        await service2.stop()

        let service3 = WorkspaceLayoutService(registry: f.registry, actions: actions, store: store)
        try await service3.start()
        #expect(await service3.layouts().isEmpty)
        await service3.stop()
    }

    @Test func fileStoreMovesCorruptAndNewerSchemaFilesAsideAsUnreadable() throws {
        let url = tempFileURL("layouts.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)

        let store = FileWorkspaceLayoutStore(fileURL: url)

        // Corrupt JSON
        try Data("{not valid json".utf8).write(to: url)
        #expect(try store.load().isEmpty)
        #expect(FileManager.default.fileExists(atPath: url.appendingPathExtension("unreadable").path))
        #expect(!FileManager.default.fileExists(atPath: url.path))

        // Newer schema version
        let futureSnapshot = WorkspaceLayoutsSnapshot(schemaVersion: 99, layouts: [
            WorkspaceLayout(name: "Future", frames: []),
        ])
        let data = try JSONEncoder().encode(futureSnapshot)
        try data.write(to: url)
        #expect(try store.load().isEmpty)
        #expect(FileManager.default.fileExists(atPath: url.appendingPathExtension("unreadable").path))
    }

    @Test func startRetainsRegistryAndStoppedServiceIgnoresMutations() async throws {
        let f = await WindowFixture()
        let app = AppInfo(pid: 100, bundleID: "com.apple.TextEdit")
        f.source.setApps([app])
        f.source.setWindows(100, [
            RawWindow(token: WindowToken(pid: 100, serial: 1), title: "Note", frame: CGRect(x: 10, y: 25, width: 300, height: 300), isMinimized: false, isEligible: true, capabilities: [.move, .resize]),
        ])

        let mutator = FakeWindowMutator()
        let actions = WindowActionService(registry: f.registry, displays: f.displays, permissions: f.permissions, mutator: mutator)
        let service = WorkspaceLayoutService(registry: f.registry, actions: actions)

        // Before start, registry has not been retained
        #expect(await f.registry.snapshot().isEmpty)
        #expect(await service.restoreLayout(WorkspaceLayout(name: "X", frames: [])).isEmpty)

        try await service.start()
        // start() retained registry so windows are visible without switcher/snapping
        #expect(await f.registry.snapshot().count == 1)

        await service.stop()
        // stop() balanced retain/release so registry is released again
        #expect(await f.registry.snapshot().isEmpty)
    }

    @Test func legacyCaptureStoresNoWindowTitlesUnlessTheUserOptsIn() async throws {
        let f = await WindowFixture()
        let app = AppInfo(pid: 100, bundleID: "com.apple.dt.Xcode")
        f.source.setApps([app])
        f.source.setWindows(100, [
            RawWindow(token: WindowToken(pid: 100, serial: 1), title: "Private Draft", frame: CGRect(x: 0, y: 0, width: 800, height: 600), isMinimized: false, isEligible: true, capabilities: [.move, .resize]),
        ])
        let service = WorkspaceLayoutService(registry: f.registry, actions: WindowActionService(registry: f.registry, displays: f.displays, permissions: f.permissions, mutator: FakeWindowMutator()), store: InMemoryWorkspaceLayoutStore())
        try await service.start()

        let layout = await service.captureCurrentLayout(name: "Default", includeTitles: false)
        #expect(layout.frames.count == 1)
        #expect(layout.frames.allSatisfy { $0.title == nil })
        #expect(layout.frames.first?.bundleID == "com.apple.dt.Xcode")
        await service.stop()
    }
}
