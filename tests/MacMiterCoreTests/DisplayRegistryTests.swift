import CoreGraphics
import Foundation
import Testing
@testable import MacMiterCore

/// Controllable display source.
final class FakeDisplayProvider: DisplayProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var displays: [DisplayDescriptor]
    private var continuations: [AsyncStream<Void>.Continuation] = []

    init(_ displays: [DisplayDescriptor]) { self.displays = displays }

    func set(_ new: [DisplayDescriptor]) {
        lock.withLock { displays = new }
        let targets = lock.withLock { continuations }
        for c in targets { c.yield(()) }
    }

    func currentDisplays() -> [DisplayDescriptor] { lock.withLock { displays } }

    func changeNotifications() -> AsyncStream<Void> {
        AsyncStream { continuation in lock.withLock { continuations.append(continuation) } }
    }
}

extension DisplayDescriptor {
    static func fixture(
        _ id: UInt32, x: CGFloat = 0, y: CGFloat = 0, w: CGFloat = 1440, h: CGFloat = 900,
        scale: CGFloat = 2, primary: Bool = false
    ) -> DisplayDescriptor {
        let frame = CGRect(x: x, y: y, width: w, height: h)
        // 25 pt menu bar at the top, as in top-left coordinates.
        let visible = CGRect(x: x, y: y + 25, width: w, height: h - 25)
        return DisplayDescriptor(id: id, frame: frame, visibleFrame: visible, scale: scale, isPrimary: primary)
    }
}

@Suite struct DisplayTopologyTests {
    let internalDisplay = DisplayDescriptor.fixture(1, primary: true)
    let external = DisplayDescriptor.fixture(2, x: 1440, y: 0, w: 2560, h: 1440, scale: 1)

    @Test func noChangeProducesNoEvents() {
        #expect(DisplayTopology.diff(old: [internalDisplay], new: [internalDisplay]).isEmpty)
    }

    @Test func addedAndRemoved() {
        #expect(DisplayTopology.diff(old: [internalDisplay], new: [internalDisplay, external]) == [.added(external)])
        #expect(DisplayTopology.diff(old: [internalDisplay, external], new: [internalDisplay]) == [.removed(2)])
    }

    @Test func frameChangeIsReportedAsChanged() {
        var moved = external
        moved = DisplayDescriptor.fixture(2, x: -2560, y: 0, w: 2560, h: 1440, scale: 1)
        #expect(DisplayTopology.diff(old: [internalDisplay, external], new: [internalDisplay, moved]) == [.changed(moved)])
    }

    @Test func primaryChangeEmitsPrimaryChanged() {
        let newInternal = DisplayDescriptor.fixture(1, primary: false)
        let newExternal = DisplayDescriptor.fixture(2, x: 1440, w: 2560, h: 1440, scale: 1, primary: true)
        let events = DisplayTopology.diff(old: [internalDisplay, external], new: [newInternal, newExternal])
        #expect(events.contains(.primaryChanged(2)))
    }

    @Test func flipConvertsBottomLeftToTopLeftIncludingNegativeOrigins() {
        // Primary is 900 high. A screen above the primary has AppKit y = 900 (bottom-left origin).
        let above = CGRect(x: 0, y: 900, width: 1440, height: 900)
        #expect(ScreenCoordinates.flip(above, primaryHeight: 900) == CGRect(x: 0, y: -900, width: 1440, height: 900))
        // A screen to the left of the primary.
        let left = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
        #expect(ScreenCoordinates.flip(left, primaryHeight: 900) == CGRect(x: -1920, y: -180, width: 1920, height: 1080))
    }

    @Test func bestDisplayPicksLargestOverlap() {
        let window = CGRect(x: 1300, y: 100, width: 600, height: 400) // mostly on external
        #expect(DisplayTopology.bestDisplay(for: window, in: [internalDisplay, external])?.id == 2)
    }

    @Test func bestDisplayFallsBackToNearestWhenOffscreen() {
        let window = CGRect(x: 9000, y: 100, width: 600, height: 400)
        #expect(DisplayTopology.bestDisplay(for: window, in: [internalDisplay, external])?.id == 2)
    }

    @Test func bestDisplayIsNilWithoutDisplays() {
        #expect(DisplayTopology.bestDisplay(for: CGRect(x: 0, y: 0, width: 10, height: 10), in: []) == nil)
    }
}

@Suite struct DisplayRegistryTests {
    @Test func snapshotReflectsProvider() async {
        let provider = FakeDisplayProvider([.fixture(1, primary: true)])
        let registry = DisplayRegistry(provider: provider)
        await registry.start()
        #expect(await registry.snapshot().map(\.id) == [1])
        await registry.stop()
    }

    /// AC-08 (automated part): reconnect a monitor and change the primary; registry updates and publishes.
    @Test func AC08_reconnectAndPrimaryChangePublishEvents() async {
        let internalOnly = [DisplayDescriptor.fixture(1, primary: true)]
        let provider = FakeDisplayProvider(internalOnly)
        let registry = DisplayRegistry(provider: provider)
        await registry.start()
        let events = registry.events()

        let ext = DisplayDescriptor.fixture(2, x: 1440, w: 2560, h: 1440, scale: 1)
        provider.set(internalOnly + [ext])
        #expect(await nextElement(from: events, timeout: .seconds(2)) == .added(ext))

        let extPrimary = DisplayDescriptor.fixture(2, x: 1440, w: 2560, h: 1440, scale: 1, primary: true)
        provider.set([.fixture(1, primary: false), extPrimary])
        var seen: [DisplayEvent] = []
        while let e = await nextElement(from: events, timeout: .milliseconds(300)) { seen.append(e) }
        #expect(seen.contains(.primaryChanged(2)))
        #expect(await registry.snapshot().first(where: \.isPrimary)?.id == 2)
        await registry.stop()
    }

    /// AC-07 (automated part): unplugging reports removal and leaves a usable fallback display.
    @Test func AC07_unplugReportsRemovalAndFallback() async {
        let ext = DisplayDescriptor.fixture(2, x: 1440, w: 2560, h: 1440, scale: 1)
        let provider = FakeDisplayProvider([.fixture(1, primary: true), ext])
        let registry = DisplayRegistry(provider: provider)
        await registry.start()
        let events = registry.events()

        provider.set([.fixture(1, primary: true)])
        #expect(await nextElement(from: events, timeout: .seconds(2)) == .removed(2))
        let window = CGRect(x: 2000, y: 100, width: 800, height: 600) // was on the external display
        #expect(await registry.display(for: window)?.id == 1)
    }

    @Test func stopEndsListeningAndIsIdempotent() async {
        let provider = FakeDisplayProvider([.fixture(1, primary: true)])
        let registry = DisplayRegistry(provider: provider)
        await registry.start()
        await registry.start()
        await registry.stop()
        let events = registry.events()
        provider.set([.fixture(1, primary: true), .fixture(2, x: 1440)])
        #expect(await nextElement(from: events, timeout: .milliseconds(200)) == nil)
    }
}

@Suite struct SystemDisplayProviderTests {
    /// Integration smoke test against the real NSScreen. Passes trivially on a headless runner.
    @Test func realDisplaysAreWellFormed() {
        let displays = SystemDisplayProvider().currentDisplays()
        for d in displays {
            #expect(d.frame.width > 0 && d.frame.height > 0)
            #expect(d.scale >= 1)
            #expect(d.frame.contains(CGPoint(x: d.visibleFrame.midX, y: d.visibleFrame.midY)))
        }
        #expect(displays.filter(\.isPrimary).count == (displays.isEmpty ? 0 : 1))
    }
}
