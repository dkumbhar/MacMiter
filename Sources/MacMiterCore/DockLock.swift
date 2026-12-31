import AppKit
import CoreGraphics
import Foundation

public enum DockEdge: Equatable, Sendable {
    case bottom, left, right
}

/// Pure decisions for the Dock lock experiment. All coordinates are top-left-origin global coordinates.
public enum DockLockPolicy {
    /// How close to a display edge the pointer must be to count as "reaching for the Dock".
    public static let triggerThickness: CGFloat = 2

    /// The edge the Dock sits on. It is the edge where a display's visible frame is inset from its frame
    /// (the top inset is the menu bar). With an auto-hidden Dock there is no inset, so assume the default
    /// bottom edge.
    public static func dockEdge(in displays: [DisplayDescriptor]) -> DockEdge {
        for d in displays {
            if d.frame.maxY - d.visibleFrame.maxY > 1 { return .bottom }
            if d.visibleFrame.minX - d.frame.minX > 1 { return .left }
            if d.frame.maxX - d.visibleFrame.maxX > 1 { return .right }
        }
        return .bottom
    }

    /// The display, other than the preferred (primary) one, whose Dock-trigger strip contains the pointer.
    /// Nil with a single display, or when the pointer is anywhere else.
    public static func guardedDisplay(
        pointer: CGPoint, displays: [DisplayDescriptor], edge: DockEdge
    ) -> DisplayDescriptor? {
        guard displays.count > 1 else { return nil }
        let t = triggerThickness
        return displays.first { d in
            guard !d.isPrimary, onBorder(pointer, d.frame) else { return false }
            switch edge {
            case .bottom: return pointer.y >= d.frame.maxY - t
            case .left: return pointer.x <= d.frame.minX + t
            case .right: return pointer.x >= d.frame.maxX - t
            }
        }
    }

    private static func onBorder(_ p: CGPoint, _ r: CGRect) -> Bool {
        p.x >= r.minX && p.x <= r.maxX && p.y >= r.minY && p.y <= r.maxY
    }
}

/// What the Dock lock does when the pointer reaches the Dock edge of a non-preferred display.
///
/// Contract (AGENTS.md: the experiment must never trap the pointer or block input): an implementation must
/// not move, warp, confine or consume pointer or keyboard events. `engage` must return immediately.
/// `disengage` must be idempotent, must undo everything `engage` did, and must be safe to call from any
/// thread, because the watchdog calls it without going through the service.
public protocol DockLockIntervening: Sendable {
    func engage(guarding display: DisplayDescriptor)
    func disengage()
}

/// The only implementation shipped. Safe native-Dock behavior has not been demonstrated on hardware, so the
/// experiment observes and counts edge contacts and changes nothing. See docs/dock-lock.md.
public struct ReportOnlyIntervention: DockLockIntervening {
    public init() {}
    public func engage(guarding display: DisplayDescriptor) {}
    public func disengage() {}
}

/// Passive pointer position source (top-left global coordinates). It can only observe: it must never
/// modify, delay or swallow an event. `stop()` must be safe to call from any thread.
public protocol PointerObserving: Sendable {
    func start(_ handler: @escaping @Sendable (CGPoint) -> Void)
    func stop()
}

public enum DockLockTrip: Equatable, Sendable {
    /// The user (or the app's emergency command) pulled the kill switch.
    case killSwitch
    /// Pointer events were left unprocessed for too long, so the service could not be trusted to react.
    case watchdogStall
}

public struct DockLockStatus: Equatable, Sendable {
    public let isRunning: Bool
    /// Why the experiment stopped itself, until it is started again.
    public let trip: DockLockTrip?
    /// How often the pointer reached the Dock edge of a non-preferred display since the last start.
    public let edgeContacts: Int
}

public struct DockLockTiming: Sendable {
    public var watchdogInterval: Duration
    /// An event older than this with nothing processed since means the service is stalled.
    public var maxLatency: Duration
    /// An intervention is released after this long even if the pointer never leaves the edge.
    public var maxEngagement: Duration

    public init(watchdogInterval: Duration, maxLatency: Duration, maxEngagement: Duration) {
        self.watchdogInterval = watchdogInterval
        self.maxLatency = maxLatency
        self.maxEngagement = maxEngagement
    }

    public static let standard = DockLockTiming(
        watchdogInterval: .milliseconds(250), maxLatency: .seconds(1), maxEngagement: .seconds(5)
    )
}

/// The isolated Dock lock experiment (F07). It is a module like any other, so it is off by default and
/// behind the same toggle. Safety design:
/// - Input is only observed (`PointerObserving`); there is no event tap and nothing can be blocked.
/// - Any intervention goes through `DockLockIntervening`, whose `disengage()` is the rollback.
/// - A watchdog, independent of this actor, rolls back and stops if the service stalls, and releases an
///   intervention that has been held too long.
/// - `killSwitch()`, `stop()`, a display change and sleep all roll back first.
public actor DockLockService: AppModule {
    /// Thread-safe state shared with the watchdog, which must work even when this actor is stuck.
    private final class Heartbeat: @unchecked Sendable {
        private let lock = NSLock()
        private var lastYield: ContinuousClock.Instant?
        private var lastConsumed: ContinuousClock.Instant?
        private var engagedSince: ContinuousClock.Instant?

        func reset() { lock.withLock { lastYield = nil; lastConsumed = nil; engagedSince = nil } }
        func noteYield() { lock.withLock { lastYield = .now } }
        func noteConsumed() { lock.withLock { lastConsumed = .now } }
        func noteEngaged() { lock.withLock { engagedSince = .now } }
        func noteDisengaged() { lock.withLock { engagedSince = nil } }

        func isStalled(maxLatency: Duration) -> Bool {
            lock.withLock {
                guard let lastYield, ContinuousClock.now - lastYield > maxLatency else { return false }
                guard let lastConsumed else { return true }
                return lastConsumed < lastYield
            }
        }

        /// Returns true once per engagement that has outlived `maxEngagement`.
        func takeExpiredEngagement(maxEngagement: Duration) -> Bool {
            lock.withLock {
                guard let engagedSince, ContinuousClock.now - engagedSince > maxEngagement else { return false }
                self.engagedSince = nil
                return true
            }
        }
    }

    public nonisolated let id = FeatureID.dockLock

    private let displays: DisplayRegistry
    private let observer: any PointerObserving
    private let intervention: any DockLockIntervening
    private let timing: DockLockTiming
    private let heartbeat = Heartbeat()

    private var running = false
    private var tripReason: DockLockTrip?
    private var tripHandler: (@Sendable (DockLockTrip) -> Void)?
    private var displaySnapshot: [DisplayDescriptor] = []
    private var engaged = false
    /// Set when the watchdog released a held intervention; cleared once the pointer leaves the edge.
    private var waitingForExit = false
    private var edgeContacts = 0
    private var tasks: [Task<Void, Never>] = []

    public init(
        displays: DisplayRegistry, observer: any PointerObserving,
        intervention: any DockLockIntervening = ReportOnlyIntervention(), timing: DockLockTiming = .standard
    ) {
        self.displays = displays
        self.observer = observer
        self.intervention = intervention
        self.timing = timing
    }

    /// Called once when the service stops itself (kill switch or watchdog), after rollback. The app uses it
    /// to switch the feature off and persist that.
    public func setTripHandler(_ handler: @escaping @Sendable (DockLockTrip) -> Void) {
        tripHandler = handler
    }

    public func status() -> DockLockStatus {
        DockLockStatus(isRunning: running, trip: tripReason, edgeContacts: edgeContacts)
    }

    // MARK: - AppModule

    public func start() async throws {
        guard !running else { return }
        running = true
        tripReason = nil
        edgeContacts = 0
        engaged = false
        waitingForExit = false
        heartbeat.reset()
        displaySnapshot = await displays.snapshot()

        // Newest point only: a slow consumer never builds a backlog.
        let (points, continuation) = AsyncStream.makeStream(of: CGPoint.self, bufferingPolicy: .bufferingNewest(1))
        let heartbeat = heartbeat
        let displayEvents = displays.events()
        let timing = timing
        let observer = observer
        let intervention = intervention
        tasks = [
            Task { [weak self] in
                for await point in points {
                    guard !Task.isCancelled, let self else { return }
                    heartbeat.noteConsumed()
                    await self.handle(point)
                }
            },
            Task { [weak self] in
                for await _ in displayEvents {
                    guard !Task.isCancelled, let self else { return }
                    await self.displaysChanged()
                }
            },
            Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: timing.watchdogInterval)
                    guard !Task.isCancelled else { return }
                    if heartbeat.isStalled(maxLatency: timing.maxLatency) {
                        // Roll back right here: this actor may be the thing that is stuck.
                        observer.stop()
                        intervention.disengage()
                        await self?.finishTrip(.watchdogStall)
                        return
                    }
                    if heartbeat.takeExpiredEngagement(maxEngagement: timing.maxEngagement) {
                        intervention.disengage()
                        await self?.engagementExpired()
                    }
                }
            },
        ]
        observer.start { point in
            heartbeat.noteYield()
            continuation.yield(point)
        }
    }

    public func stop() async {
        guard running else { return }
        teardown()
    }

    /// Emergency stop: rolls back, stops observing and reports the trip. Works whether or not it runs.
    public func killSwitch() async {
        intervention.disengage()
        finishTrip(.killSwitch)
    }

    // MARK: - Event handling

    private func handle(_ point: CGPoint) {
        guard running else { return }
        let edge = DockLockPolicy.dockEdge(in: displaySnapshot)
        guard let display = DockLockPolicy.guardedDisplay(pointer: point, displays: displaySnapshot, edge: edge) else {
            waitingForExit = false
            rollbackIfEngaged()
            return
        }
        guard !engaged, !waitingForExit else { return }
        engaged = true
        edgeContacts += 1
        heartbeat.noteEngaged()
        intervention.engage(guarding: display)
    }

    private func displaysChanged() async {
        guard running else { return }
        rollbackIfEngaged()
        waitingForExit = false
        displaySnapshot = await displays.snapshot()
    }

    private func engagementExpired() {
        guard running, engaged else { return }
        engaged = false
        waitingForExit = true
        AppLog.dock.info("Dock lock released a held intervention after the time limit")
    }

    private func rollbackIfEngaged() {
        guard engaged else { return }
        engaged = false
        heartbeat.noteDisengaged()
        intervention.disengage()
    }

    private func finishTrip(_ reason: DockLockTrip) {
        guard running else { return }
        teardown()
        tripReason = reason
        AppLog.dock.error("Dock lock stopped itself: \(String(describing: reason), privacy: .public)")
        tripHandler?(reason)
    }

    /// Rollback, then release every hook.
    private func teardown() {
        running = false
        observer.stop()
        for task in tasks { task.cancel() }
        tasks = []
        engaged = false
        waitingForExit = false
        heartbeat.noteDisengaged()
        intervention.disengage()
    }
}


/// Passive global pointer observation with an `NSEvent` monitor (public API). A monitor receives copies of
/// events and cannot modify or block them, so it cannot trap the pointer. Whether macOS delivers global
/// mouse-moved events without a new permission is unverified (BLOCKED_MANUAL).
public final class SystemPointerObserver: PointerObserving, @unchecked Sendable {
    private let lock = NSLock()
    private var monitor: Any?
    private var generation = 0

    public init() {}

    public func start(_ handler: @escaping @Sendable (CGPoint) -> Void) {
        let wanted = lock.withLock { () -> Int in generation += 1; return generation }
        DispatchQueue.main.async { [self] in
            guard lock.withLock({ generation }) == wanted else { return }
            let installed = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { _ in
                guard let primary = NSScreen.screens.first else { return }
                let location = NSEvent.mouseLocation
                handler(CGPoint(x: location.x, y: primary.frame.height - location.y))
            }
            lock.withLock { monitor = installed }
        }
    }

    public func stop() {
        lock.withLock { generation += 1 }
        DispatchQueue.main.async { [self] in
            let removed = lock.withLock { () -> Any? in
                defer { monitor = nil }
                return monitor
            }
            if let removed { NSEvent.removeMonitor(removed) }
        }
    }
}
