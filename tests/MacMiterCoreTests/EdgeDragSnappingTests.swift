import CoreGraphics
import Foundation
import Testing
@testable import MacMiterCore

final class FakeDragObserver: DragObserving, @unchecked Sendable {
    private let lock = NSLock()
    private var handler: (@Sendable (DragEvent) -> Void)?

    func start(_ handler: @escaping @Sendable (DragEvent) -> Void) {
        lock.withLock { self.handler = handler }
    }

    func stop() {
        lock.withLock { self.handler = nil }
    }

    func emit(_ event: DragEvent) {
        let h = lock.withLock { self.handler }
        h?(event)
    }
}

final class FakeSnapPreviewPresenter: SnapPreviewPresenting, @unchecked Sendable {
    private let lock = NSLock()
    private var shownFrames: [CGRect] = []
    private var isVisible = false

    var previewFrames: [CGRect] { lock.withLock { shownFrames } }
    var visible: Bool { lock.withLock { isVisible } }

    func showPreview(frame: CGRect, on display: DisplayDescriptor) async {
        lock.withLock {
            shownFrames.append(frame)
            isVisible = true
        }
    }

    func hidePreview() async {
        lock.withLock {
            isVisible = false
        }
    }
}

@Suite struct EdgeDragSnappingTests {
    let display = DisplayDescriptor(
        id: DisplayID(1),
        frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
        visibleFrame: CGRect(x: 0, y: 25, width: 1440, height: 875),
        scale: 2,
        isPrimary: true
    )

    @Test func detectorIdentifiesEdgesAndCorners() {
        let settings = SnapSettings(edgeSnappingEnabled: true, edgeThreshold: 20)
        let displays = [display]

        // Top edge (middle) -> Maximize
        let topTarget = EdgeDragDetector.target(for: CGPoint(x: 720, y: 5), in: displays, settings: settings)
        #expect(topTarget?.target == SnapTarget.preset(.maximize, targetFrame: CGRect(x: 0, y: 25, width: 1440, height: 875)))

        // Left edge (middle) -> Left Half
        let leftTarget = EdgeDragDetector.target(for: CGPoint(x: 5, y: 450), in: displays, settings: settings)
        #expect(leftTarget?.target == SnapTarget.preset(.leftHalf, targetFrame: CGRect(x: 0, y: 25, width: 720, height: 875)))

        // Right edge (middle) -> Right Half
        let rightTarget = EdgeDragDetector.target(for: CGPoint(x: 1435, y: 450), in: displays, settings: settings)
        #expect(rightTarget?.target == SnapTarget.preset(.rightHalf, targetFrame: CGRect(x: 720, y: 25, width: 720, height: 875)))

        // Bottom edge (middle) -> Bottom Half
        let bottomTarget = EdgeDragDetector.target(for: CGPoint(x: 720, y: 895), in: displays, settings: settings)
        #expect(bottomTarget?.target == SnapTarget.preset(.bottomHalf, targetFrame: CGRect(x: 0, y: 462.5, width: 1440, height: 437.5)))

        // Top Left corner -> Top Left
        let topLeftTarget = EdgeDragDetector.target(for: CGPoint(x: 5, y: 5), in: displays, settings: settings)
        #expect(topLeftTarget?.target == SnapTarget.preset(.topLeft, targetFrame: CGRect(x: 0, y: 25, width: 720, height: 437.5)))

        // Top Right corner -> Top Right
        let topRightTarget = EdgeDragDetector.target(for: CGPoint(x: 1435, y: 5), in: displays, settings: settings)
        #expect(topRightTarget?.target == SnapTarget.preset(.topRight, targetFrame: CGRect(x: 720, y: 25, width: 720, height: 437.5)))
    }

    @Test func detectorIdentifiesCustomLayoutZones() {
        var settings = SnapSettings(edgeSnappingEnabled: true)
        let layout = CustomSnapLayout.leftSidebar
        settings.activeCustomLayoutID = layout.id

        let displays = [display]

        // Pointer in Left Sidebar (x in 0...30% of 1440 = 0...432)
        let sidebarTarget = EdgeDragDetector.target(for: CGPoint(x: 200, y: 300), in: displays, settings: settings, customLayout: layout)
        guard case .customZone(let zone, let frame)? = sidebarTarget?.target else {
            Issue.record("Expected customZone")
            return
        }
        #expect(zone.name == "Sidebar")
        #expect(frame == CGRect(x: 0, y: 25, width: 432, height: 875))

        // Pointer in Main Area (x in 30%...100% of 1440 = 432...1440)
        let mainTarget = EdgeDragDetector.target(for: CGPoint(x: 800, y: 300), in: displays, settings: settings, customLayout: layout)
        guard case .customZone(let zone2, let frame2)? = mainTarget?.target else {
            Issue.record("Expected customZone for main area")
            return
        }
        #expect(zone2.name == "Main Area")
        #expect(frame2 == CGRect(x: 432, y: 25, width: 1008, height: 875))
    }

    @Test func edgeDragSnappingServiceTriggersPreviewAndAppliesSnapOnDrop() async throws {
        let f = await WindowFixture()
        f.source.setApps([AppInfo(pid: 100, bundleID: "com.example.app")])
        f.source.setWindows(100, [RawWindow(
            token: WindowToken(pid: 100, serial: 1),
            title: "Test",
            frame: CGRect(x: 100, y: 100, width: 600, height: 400),
            isMinimized: false,
            isEligible: true,
            capabilities: [.move, .resize, .focus, .close]
        )])
        await f.registry.retain()

        let mutator = FakeWindowMutator()
        let actions = WindowActionService(
            registry: f.registry,
            displays: f.displays,
            permissions: f.permissions,
            mutator: mutator
        )

        let observer = FakeDragObserver()
        let presenter = FakeSnapPreviewPresenter()
        let settingsStore = InMemorySnapSettingsStore(initial: SnapSettings(edgeSnappingEnabled: true))
        let layoutStore = InMemoryCustomSnapLayoutStore()

        let service = EdgeDragSnappingService(
            displays: f.displays,
            registry: f.registry,
            actions: actions,
            observer: observer,
            presenter: presenter,
            settingsStore: settingsStore,
            layoutStore: layoutStore
        )

        try await service.start()

        // Grab the window by its title bar, then drag to the left edge (x=5, y=300)
        await service.handle(.dragged(CGPoint(x: 300, y: 110)))
        await service.handle(.dragged(CGPoint(x: 5, y: 300)))
        #expect(presenter.visible)
        #expect(presenter.previewFrames.last == CGRect(x: 0, y: 25, width: 720, height: 875))

        // Drop (end drag)
        await service.handle(.ended(CGPoint(x: 5, y: 300)))
        #expect(!presenter.visible)
        #expect(mutator.calls == [.setFrame(CGRect(x: 0, y: 25, width: 720, height: 875), WindowToken(pid: 100, serial: 1))])

        await service.stop()
    }

    private func makeDragService(windows: [RawWindow], focused: WindowToken? = nil) async
        -> (EdgeDragSnappingService, FakeWindowMutator, WindowFixture) {
        let f = await WindowFixture()
        f.source.setApps([AppInfo(pid: 100, bundleID: "com.example.app")])
        f.source.setWindows(100, windows)
        if let focused { f.source.setFocused(focused) }
        await f.registry.retain()
        let mutator = FakeWindowMutator()
        let actions = WindowActionService(registry: f.registry, displays: f.displays, permissions: f.permissions, mutator: mutator)
        let service = EdgeDragSnappingService(
            displays: f.displays, registry: f.registry, actions: actions, observer: FakeDragObserver(),
            presenter: FakeSnapPreviewPresenter(),
            settingsStore: InMemorySnapSettingsStore(initial: SnapSettings(edgeSnappingEnabled: true)),
            layoutStore: InMemoryCustomSnapLayoutStore())
        return (service, mutator, f)
    }

    private func raw(_ serial: UInt64, _ frame: CGRect, minimized: Bool = false) -> RawWindow {
        RawWindow(token: WindowToken(pid: 100, serial: serial), title: "W\(serial)", frame: frame,
                  isMinimized: minimized, isEligible: true, capabilities: [.move, .resize, .focus, .close])
    }

    @Test func dropSnapsTheWindowUnderTheDragStartNotTheMostRecentWindow() async throws {
        // W1 is most recently used (focused); the user drags W2 by its title bar.
        let w1 = raw(1, CGRect(x: 100, y: 100, width: 400, height: 300))
        let w2 = raw(2, CGRect(x: 800, y: 400, width: 400, height: 300))
        let (service, mutator, f) = await makeDragService(windows: [w1, w2], focused: w1.token)
        try await service.start()

        await service.handle(.dragged(CGPoint(x: 900, y: 410)))   // inside W2's title bar
        await service.handle(.dragged(CGPoint(x: 5, y: 300)))     // reach the left edge
        await service.handle(.ended(CGPoint(x: 5, y: 300)))

        #expect(mutator.calls == [.setFrame(CGRect(x: 0, y: 25, width: 720, height: 875), w2.token)])
        await service.stop(); await f.registry.release(); await f.displays.stop()
    }

    @Test func dragThatStartsOutsideAnyWindowDoesNotSnapAnything() async throws {
        let w1 = raw(1, CGRect(x: 100, y: 100, width: 400, height: 300))
        let (service, mutator, f) = await makeDragService(windows: [w1], focused: w1.token)
        try await service.start()

        await service.handle(.dragged(CGPoint(x: 1000, y: 800)))  // desktop, no window here
        await service.handle(.dragged(CGPoint(x: 5, y: 300)))
        await service.handle(.ended(CGPoint(x: 5, y: 300)))

        #expect(mutator.calls.isEmpty)
        await service.stop(); await f.registry.release(); await f.displays.stop()
    }

    @Test func overlappingWindowsResolveToTheMostRecentlyUsedOneUnderThePointer() async throws {
        // Both windows contain the drag start; the more recent (front) window wins.
        let back = raw(1, CGRect(x: 100, y: 100, width: 600, height: 500))
        let front = raw(2, CGRect(x: 200, y: 150, width: 400, height: 300))
        let (service, mutator, f) = await makeDragService(windows: [back, front], focused: front.token)
        try await service.start()

        await service.handle(.dragged(CGPoint(x: 300, y: 160)))
        await service.handle(.dragged(CGPoint(x: 5, y: 300)))
        await service.handle(.ended(CGPoint(x: 5, y: 300)))

        let tokens = mutator.calls.compactMap { call -> WindowToken? in if case .setFrame(_, let t) = call { return t } else { return nil } }
        #expect(tokens == [front.token])
        await service.stop(); await f.registry.release(); await f.displays.stop()
    }

    @Test func eachDragPicksItsOwnWindow() async throws {
        let w1 = raw(1, CGRect(x: 100, y: 100, width: 400, height: 300))
        let w2 = raw(2, CGRect(x: 800, y: 400, width: 400, height: 300))
        let (service, mutator, f) = await makeDragService(windows: [w1, w2], focused: w1.token)
        try await service.start()

        await service.handle(.dragged(CGPoint(x: 900, y: 410)))
        await service.handle(.dragged(CGPoint(x: 5, y: 300)))
        await service.handle(.ended(CGPoint(x: 5, y: 300)))
        await service.handle(.dragged(CGPoint(x: 150, y: 110)))
        await service.handle(.dragged(CGPoint(x: 1435, y: 300)))
        await service.handle(.ended(CGPoint(x: 1435, y: 300)))

        let tokens = mutator.calls.compactMap { call -> WindowToken? in if case .setFrame(_, let t) = call { return t } else { return nil } }
        #expect(tokens == [w2.token, w1.token])
        await service.stop(); await f.registry.release(); await f.displays.stop()
    }

    @Test func aSettingChangedDuringADragAppliesFromTheNextDrag() async throws {
        let w1 = raw(1, CGRect(x: 100, y: 100, width: 400, height: 300))
        let f = await WindowFixture()
        f.source.setApps([AppInfo(pid: 100, bundleID: "com.example.app")])
        f.source.setWindows(100, [w1])
        await f.registry.retain()
        let presenter = FakeSnapPreviewPresenter()
        let store = InMemorySnapSettingsStore(initial: SnapSettings(edgeSnappingEnabled: true))
        let service = EdgeDragSnappingService(
            displays: f.displays, registry: f.registry,
            actions: WindowActionService(registry: f.registry, displays: f.displays, permissions: f.permissions, mutator: FakeWindowMutator()),
            observer: FakeDragObserver(), presenter: presenter, settingsStore: store, layoutStore: InMemoryCustomSnapLayoutStore())
        try await service.start()

        await service.handle(.dragged(CGPoint(x: 150, y: 110)))
        try store.save(SnapSettings(edgeSnappingEnabled: false))  // changed mid-drag
        await service.handle(.dragged(CGPoint(x: 5, y: 300)))
        #expect(presenter.visible, "the current drag keeps the settings it started with")
        await service.handle(.ended(CGPoint(x: 5, y: 300)))

        await service.handle(.dragged(CGPoint(x: 150, y: 110)))
        await service.handle(.dragged(CGPoint(x: 5, y: 300)))
        #expect(!presenter.visible, "the next drag reads the new settings")
        await service.stop(); await f.registry.release(); await f.displays.stop()
    }
}
