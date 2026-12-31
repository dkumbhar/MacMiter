import CoreGraphics
import Foundation
import Testing
@testable import MacMiterCore

final class FakePointerObserver: PointerObserving, @unchecked Sendable {
    private let lock = NSLock()
    private var handler: (@Sendable (CGPoint) -> Void)?
    private var starts = 0

    var isRunning: Bool { lock.withLock { handler != nil } }
    var startCount: Int { lock.withLock { starts } }

    func start(_ handler: @escaping @Sendable (CGPoint) -> Void) { lock.withLock { self.handler = handler; starts += 1 } }
    func stop() { lock.withLock { handler = nil } }
    func move(to point: CGPoint) {
        let h = lock.withLock { handler }
        h?(point)
    }
}

/// Records every call in order. `engageDelay` blocks the caller, which simulates a stuck service.
final class FakeIntervention: DockLockIntervening, @unchecked Sendable {
    private let lock = NSLock()
    private var log: [String] = []
    private let engageDelay: TimeInterval

    init(engageDelay: TimeInterval = 0) { self.engageDelay = engageDelay }

    var calls: [String] { lock.withLock { log } }
    var engageCount: Int { calls.filter { $0 == "engage" }.count }
    var disengageCount: Int { calls.filter { $0 == "disengage" }.count }

    func engage(guarding display: DisplayDescriptor) {
        lock.withLock { log.append("engage") }
        if engageDelay > 0 { Thread.sleep(forTimeInterval: engageDelay) }
        lock.withLock { log.append("engage-returned") }
    }
    func disengage() { lock.withLock { log.append("disengage") } }
}

/// The edge zones on the fixture displays: primary 0..1440 x 0..900, external 1440..4000 x 0..1440.
private enum Points {
    static let externalBottomEdge = CGPoint(x: 2000, y: 1439)
    static let externalMiddle = CGPoint(x: 2000, y: 700)
    static let primaryBottomEdge = CGPoint(x: 500, y: 899)
}

@Suite struct DockLockPolicyTests {
    let primary = DisplayDescriptor.fixture(1, primary: true)
    let external = DisplayDescriptor.fixture(2, x: 1440, y: 0, w: 2560, h: 1440, scale: 1)

    @Test func dockEdgeDefaultsToBottomWhenNoDockInsetIsVisible() {
        #expect(DockLockPolicy.dockEdge(in: [primary, external]) == .bottom)
        #expect(DockLockPolicy.dockEdge(in: []) == .bottom)
    }

    @Test func dockEdgeFollowsTheInsetOfTheVisibleFrame() {
        func display(visible: CGRect) -> DisplayDescriptor {
            DisplayDescriptor(
                id: 1, frame: CGRect(x: 0, y: 0, width: 1440, height: 900), visibleFrame: visible, scale: 2, isPrimary: true
            )
        }
        #expect(DockLockPolicy.dockEdge(in: [display(visible: CGRect(x: 0, y: 25, width: 1440, height: 800))]) == .bottom)
        #expect(DockLockPolicy.dockEdge(in: [display(visible: CGRect(x: 80, y: 25, width: 1360, height: 875))]) == .left)
        #expect(DockLockPolicy.dockEdge(in: [display(visible: CGRect(x: 0, y: 25, width: 1360, height: 875))]) == .right)
    }

    @Test func onlyTheDockEdgeOfANonPreferredDisplayIsGuarded() {
        let both = [primary, external]
        #expect(DockLockPolicy.guardedDisplay(pointer: Points.externalBottomEdge, displays: both, edge: .bottom)?.id == 2)
        #expect(DockLockPolicy.guardedDisplay(pointer: Points.externalMiddle, displays: both, edge: .bottom) == nil)
        #expect(DockLockPolicy.guardedDisplay(pointer: Points.primaryBottomEdge, displays: both, edge: .bottom) == nil)
        // The bottom strip is not the left strip.
        #expect(DockLockPolicy.guardedDisplay(pointer: Points.externalBottomEdge, displays: both, edge: .left) == nil)
        #expect(DockLockPolicy.guardedDisplay(pointer: CGPoint(x: 1441, y: 700), displays: both, edge: .left)?.id == 2)
        #expect(DockLockPolicy.guardedDisplay(pointer: CGPoint(x: 3999, y: 700), displays: both, edge: .right)?.id == 2)
    }

    @Test func aSingleDisplayIsNeverGuarded() {
        #expect(DockLockPolicy.guardedDisplay(pointer: Points.primaryBottomEdge, displays: [primary], edge: .bottom) == nil)
    }

    @Test func pointerOutsideEveryDisplayIsNotGuarded() {
        #expect(DockLockPolicy.guardedDisplay(pointer: CGPoint(x: 9000, y: 9000), displays: [primary, external], edge: .bottom) == nil)
    }
}

@Suite struct DockLockKillSwitchTests {
    struct Setup {
        let service: DockLockService
        let observer: FakePointerObserver
        let intervention: FakeIntervention
        let provider: FakeDisplayProvider
        let displays: DisplayRegistry
        let trips: TripLog
    }

    final class TripLog: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [DockLockTrip] = []
        var all: [DockLockTrip] { lock.withLock { list } }
        func add(_ t: DockLockTrip) { lock.withLock { list.append(t) } }
    }

    private func setup(
        engageDelay: TimeInterval = 0,
        timing: DockLockTiming = DockLockTiming(watchdogInterval: .milliseconds(20), maxLatency: .seconds(5), maxEngagement: .seconds(30))
    ) async -> Setup {
        let provider = FakeDisplayProvider([
            .fixture(1, primary: true), .fixture(2, x: 1440, y: 0, w: 2560, h: 1440, scale: 1),
        ])
        let displays = DisplayRegistry(provider: provider)
        await displays.start()
        let observer = FakePointerObserver()
        let intervention = FakeIntervention(engageDelay: engageDelay)
        let service = DockLockService(displays: displays, observer: observer, intervention: intervention, timing: timing)
        let trips = TripLog()
        await service.setTripHandler { trips.add($0) }
        return Setup(service: service, observer: observer, intervention: intervention, provider: provider, displays: displays, trips: trips)
    }

    // MARK: Feature flag

    @Test func dockLockIsOffUnlessTheUserTurnsItOn() async throws {
        let s = await setup()
        let manager = ModuleManager(modules: [s.service], store: InMemorySettingsStore(.defaults), permissions: allGrantedPermissions())
        await manager.bootstrap()
        #expect(await manager.state(for: .dockLock) == .stopped)
        #expect(!s.observer.isRunning)
        #expect(s.observer.startCount == 0)

        try await manager.setEnabled(.dockLock, true)
        #expect(await manager.state(for: .dockLock) == .running)
        #expect(s.observer.isRunning)
        await manager.shutdown()
        #expect(!s.observer.isRunning)
    }

    // MARK: Observation and engagement

    @Test func startingTwiceInstallsOneObserver() async throws {
        let s = await setup()
        try await s.service.start()
        try await s.service.start()
        #expect(s.observer.startCount == 1)
        await s.service.stop()
    }

    @Test func reachingTheDockEdgeOfAnotherDisplayEngagesOnceAndLeavingReleases() async throws {
        let s = await setup()
        try await s.service.start()

        s.observer.move(to: Points.externalBottomEdge)
        #expect(await waitUntil { s.intervention.engageCount == 1 })
        s.observer.move(to: CGPoint(x: 2100, y: 1439)) // still on the edge
        try? await Task.sleep(for: .milliseconds(60))
        #expect(s.intervention.engageCount == 1)

        s.observer.move(to: Points.externalMiddle)
        #expect(await waitUntil { s.intervention.disengageCount == 1 })
        #expect(await s.service.status().edgeContacts == 1)
        await s.service.stop()
    }

    @Test func thePreferredDisplayEdgeAndTheMiddleOfScreensNeverEngage() async throws {
        let s = await setup()
        try await s.service.start()
        s.observer.move(to: Points.primaryBottomEdge)
        s.observer.move(to: Points.externalMiddle)
        try? await Task.sleep(for: .milliseconds(80))
        #expect(s.intervention.engageCount == 0)
        await s.service.stop()
    }

    /// AC-10 (automated part): the shipped default only reports. It performs no intervention at all.
    @Test func AC10_defaultInterventionOnlyObservesAndCounts() async throws {
        let provider = FakeDisplayProvider([.fixture(1, primary: true), .fixture(2, x: 1440, y: 0, w: 2560, h: 1440, scale: 1)])
        let displays = DisplayRegistry(provider: provider)
        await displays.start()
        let observer = FakePointerObserver()
        let service = DockLockService(displays: displays, observer: observer)
        try await service.start()
        observer.move(to: Points.externalBottomEdge)
        #expect(await waitUntil { await service.status().edgeContacts == 1 })
        #expect(await service.status().isRunning)
        await service.stop()
    }

    // MARK: Rollback and kill switch (AC-11)

    @Test func AC11_stopRollsBackAndReleasesTheObserver() async throws {
        let s = await setup()
        try await s.service.start()
        s.observer.move(to: Points.externalBottomEdge)
        #expect(await waitUntil { s.intervention.engageCount == 1 })

        await s.service.stop()
        #expect(s.intervention.calls.last == "disengage")
        #expect(!s.observer.isRunning)
        #expect(await !s.service.status().isRunning)
        #expect(s.trips.all.isEmpty) // an ordinary stop is not a trip
    }

    @Test func AC11_killSwitchRollsBackStopsAndReportsOnce() async throws {
        let s = await setup()
        try await s.service.start()
        s.observer.move(to: Points.externalBottomEdge)
        #expect(await waitUntil { s.intervention.engageCount == 1 })

        await s.service.killSwitch()
        await s.service.killSwitch() // pressing it twice is harmless
        #expect(s.intervention.calls.last == "disengage")
        #expect(!s.observer.isRunning)
        let status = await s.service.status()
        #expect(!status.isRunning)
        #expect(status.trip == .killSwitch)
        #expect(s.trips.all == [.killSwitch])
    }

    @Test func killSwitchWorksEvenWhenNothingIsRunning() async {
        let s = await setup()
        await s.service.killSwitch()
        #expect(s.trips.all.isEmpty)
        #expect(s.intervention.disengageCount >= 1)
    }

    @Test func startingAgainAfterATripClearsTheTrip() async throws {
        let s = await setup()
        try await s.service.start()
        await s.service.killSwitch()
        try await s.service.start()
        #expect(await s.service.status().trip == nil)
        #expect(await s.service.status().isRunning)
        #expect(s.observer.startCount == 2)
        await s.service.stop()
    }

    @Test func AC11_killSwitchThroughTheManagerSwitchesTheFeatureOffAndPersistsIt() async throws {
        let s = await setup()
        let store = InMemorySettingsStore(AppSettings(enabledModules: [.dockLock]))
        let manager = ModuleManager(modules: [s.service], store: store, permissions: allGrantedPermissions())
        await s.service.setTripHandler { _ in Task { try? await manager.setEnabled(.dockLock, false) } }
        await manager.bootstrap()
        #expect(await manager.state(for: .dockLock) == .running)

        await s.service.killSwitch()
        #expect(await waitUntil { await manager.state(for: .dockLock) == .stopped })
        #expect(await waitUntil { !store.current.enabledModules.contains(.dockLock) })
        #expect(!s.observer.isRunning)
        await manager.shutdown()
    }

    @Test func sleepStopsTheExperimentLikeAnyOtherModule() async throws {
        let s = await setup()
        let manager = ModuleManager(
            modules: [s.service], store: InMemorySettingsStore(AppSettings(enabledModules: [.dockLock])),
            permissions: allGrantedPermissions()
        )
        await manager.bootstrap()
        #expect(s.observer.isRunning)
        await manager.suspend()
        #expect(!s.observer.isRunning)
        #expect(s.intervention.calls.last == "disengage")
        await manager.resume()
        #expect(s.observer.isRunning)
        await manager.shutdown()
    }

    // MARK: Displays (AC-08, second clause)

    @Test func AC08_aDisplayChangeRollsBackAndUsesTheNewTopology() async throws {
        let s = await setup()
        try await s.service.start()
        s.observer.move(to: Points.externalBottomEdge)
        #expect(await waitUntil { s.intervention.engageCount == 1 })

        // The external display is unplugged.
        s.provider.set([.fixture(1, primary: true)])
        #expect(await waitUntil { s.intervention.disengageCount >= 1 })

        // With one display nothing can be guarded any more.
        s.observer.move(to: Points.externalBottomEdge)
        try? await Task.sleep(for: .milliseconds(80))
        #expect(s.intervention.engageCount == 1)
        #expect(await s.service.status().isRunning)
        await s.service.stop()
    }

    // MARK: Watchdog

    @Test func watchdogRollsBackWithoutTheServiceWhenItStalls() async throws {
        // The first engage blocks for 2 s, which stalls the service while more pointer events arrive. The stall
        // must outlast the watchdog's rollback on a loaded CI runner, so it is long compared to the 100 ms budget.
        let timing = DockLockTiming(watchdogInterval: .milliseconds(20), maxLatency: .milliseconds(100), maxEngagement: .seconds(30))
        let s = await setup(engageDelay: 2.0, timing: timing)
        try await s.service.start()

        s.observer.move(to: Points.externalBottomEdge)
        #expect(await waitUntil { s.intervention.calls.contains("engage") })
        s.observer.move(to: CGPoint(x: 2100, y: 1439)) // arrives while the service is stuck

        // Rolled back by the watchdog itself, while engage has still not returned.
        #expect(await waitUntil(timeout: .milliseconds(1500)) { s.intervention.calls.contains("disengage") })
        #expect(!s.intervention.calls.contains("engage-returned"))
        #expect(!s.observer.isRunning)

        // Once the actor is free again it finishes the trip and reports it.
        #expect(await waitUntil(timeout: .seconds(5)) { await s.service.status().trip == .watchdogStall })
        #expect(await !s.service.status().isRunning)
        #expect(s.trips.all == [.watchdogStall])
        #expect(s.intervention.calls.last == "disengage")
    }

    @Test func aHealthyServiceIsNeverTrippedByTheWatchdog() async throws {
        // Keep this healthy-stream check meaningful under parallel CI load. The separate stall test
        // exercises the short 100 ms detection bound while deliberately blocking the service actor.
        let timing = DockLockTiming(watchdogInterval: .milliseconds(20), maxLatency: .seconds(2), maxEngagement: .seconds(30))
        let s = await setup(timing: timing)
        try await s.service.start()
        for i in 0..<50 {
            s.observer.move(to: CGPoint(x: 1500 + CGFloat(i), y: 500))
            try? await Task.sleep(for: .milliseconds(6))
        }
        try? await Task.sleep(for: .milliseconds(2_100))
        #expect(await s.service.status().isRunning)
        #expect(await s.service.status().trip == nil)
        await s.service.stop()
    }

    @Test func watchdogReleasesAnInterventionHeldTooLongAndWaitsForThePointerToLeave() async throws {
        let timing = DockLockTiming(watchdogInterval: .milliseconds(10), maxLatency: .seconds(5), maxEngagement: .milliseconds(80))
        let s = await setup(timing: timing)
        try await s.service.start()

        s.observer.move(to: Points.externalBottomEdge)
        #expect(await waitUntil { s.intervention.engageCount == 1 })
        #expect(await waitUntil(timeout: .seconds(2)) { s.intervention.disengageCount >= 1 })
        #expect(await s.service.status().isRunning) // released, not tripped

        // Still at the edge: not engaged again.
        s.observer.move(to: CGPoint(x: 2050, y: 1439))
        try? await Task.sleep(for: .milliseconds(100))
        #expect(s.intervention.engageCount == 1)

        // Leaving and coming back re-arms it.
        s.observer.move(to: Points.externalMiddle)
        try? await Task.sleep(for: .milliseconds(60)) // the stream keeps only the newest point
        s.observer.move(to: Points.externalBottomEdge)
        #expect(await waitUntil { s.intervention.engageCount == 2 })
        await s.service.stop()
    }
}
