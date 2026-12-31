import CoreGraphics
import Foundation
import Testing
@testable import MacMiterCore

/// Controllable window source standing in for Accessibility + NSWorkspace.
final class FakeWindowSource: WindowSource, @unchecked Sendable {
    private let lock = NSLock()
    private var apps: [AppInfo] = []
    private var results: [pid_t: Result<[RawWindow], WindowQueryError>] = [:]
    private var focused: WindowToken?
    /// A focused window the source can only identify after `windows(of:)` has enumerated its app (like the real AX source).
    private var focusedAfterEnumeration: (token: WindowToken, baseline: Int)?
    private var continuations: [UUID: AsyncStream<WindowSourceEvent>.Continuation] = [:]
    private var queryCounts: [pid_t: Int] = [:]

    var activeSubscriptions: Int { lock.withLock { continuations.count } }
    func queryCount(_ pid: pid_t) -> Int { lock.withLock { queryCounts[pid, default: 0] } }

    func setApps(_ new: [AppInfo]) { lock.withLock { apps = new } }
    func setWindows(_ pid: pid_t, _ windows: [RawWindow]) { lock.withLock { results[pid] = .success(windows) } }
    func setFailure(_ pid: pid_t, _ error: WindowQueryError) { lock.withLock { results[pid] = .failure(error) } }
    func setFocused(_ token: WindowToken?) { lock.withLock { focused = token } }
    func setFocusedAfterEnumeration(_ token: WindowToken) {
        lock.withLock { focusedAfterEnumeration = (token, queryCounts[token.pid, default: 0]) }
    }
    func emit(_ event: WindowSourceEvent) {
        let targets = lock.withLock { Array(continuations.values) }
        for c in targets { c.yield(event) }
    }

    func runningApps() -> [AppInfo] { lock.withLock { apps } }

    func windows(of pid: pid_t) async throws(WindowQueryError) -> [RawWindow] {
        let result = lock.withLock { () -> Result<[RawWindow], WindowQueryError> in
            queryCounts[pid, default: 0] += 1
            return results[pid] ?? .success([])
        }
        return try result.get()
    }

    func focusedWindow() async -> WindowToken? {
        lock.withLock {
            if let pending = focusedAfterEnumeration, queryCounts[pending.token.pid, default: 0] > pending.baseline {
                return pending.token
            }
            return focused
        }
    }

    func events() -> AsyncStream<WindowSourceEvent> {
        AsyncStream { continuation in
            let id = UUID()
            lock.withLock { continuations[id] = continuation }
            continuation.onTermination = { [weak self] _ in
                self?.lock.withLock { self?.continuations[id] = nil }
            }
        }
    }
}

extension RawWindow {
    static func fixture(
        pid: pid_t, serial: UInt64, title: String? = "Window", frame: CGRect = CGRect(x: 100, y: 100, width: 800, height: 600),
        minimized: Bool = false, eligible: Bool = true
    ) -> RawWindow {
        RawWindow(
            token: WindowToken(pid: pid, serial: serial), title: title, frame: frame, isMinimized: minimized,
            isEligible: eligible, capabilities: [.focus, .move, .resize, .close]
        )
    }
}

struct WindowFixture {
    let source = FakeWindowSource()
    let checker = FakePermissionChecker(granted: [.accessibility])
    let permissions: PermissionService
    let displays: DisplayRegistry
    let registry: WindowRegistry

    init(granted: Bool = true) async {
        if !granted { checker.revoke(.accessibility) }
        permissions = PermissionService(checker: checker)
        let provider = FakeDisplayProvider([.fixture(1, primary: true), .fixture(2, x: 1440, w: 2560, h: 1440, scale: 1)])
        displays = DisplayRegistry(provider: provider)
        await displays.start()
        registry = WindowRegistry(source: source, permissions: permissions, displays: displays, debounce: .milliseconds(5))
    }
}

@Suite struct WindowRegistryTests {
    private let appA = AppInfo(pid: 100, bundleID: "com.example.a")
    private let appB = AppInfo(pid: 200, bundleID: "com.example.b")

    @Test func enumeratesOnlyEligibleWindows() async {
        let f = await WindowFixture()
        f.source.setApps([appA])
        f.source.setWindows(100, [.fixture(pid: 100, serial: 1), .fixture(pid: 100, serial: 2, eligible: false)])
        await f.registry.retain()
        let snapshot = await f.registry.snapshot()
        #expect(snapshot.count == 1)
        #expect(snapshot.first?.bundleID == "com.example.a")
        #expect(snapshot.first?.pid == 100)
        await f.registry.release()
    }

    @Test func windowIDIsStableAcrossTitleChangesAndNotDerivedFromTitle() async {
        let f = await WindowFixture()
        f.source.setApps([appA])
        f.source.setWindows(100, [.fixture(pid: 100, serial: 1, title: "Draft")])
        await f.registry.retain()
        let events = f.registry.events()
        let first = await f.registry.snapshot()[0]

        f.source.setWindows(100, [.fixture(pid: 100, serial: 1, title: "Final")])
        f.source.emit(.windowsChanged(100))
        let updated = await nextElement(from: events, timeout: .seconds(2))
        guard case .updated(let d)? = updated else { Issue.record("expected .updated, got \(String(describing: updated))"); return }
        #expect(d.id == first.id)
        #expect(d.title == "Final")
        await f.registry.release()
    }

    /// AC-04 (automated part): three windows, most-recently-used order, resolvable for focusing.
    @Test func AC04_threeWindowsOrderedByMostRecentFocus() async {
        let f = await WindowFixture()
        f.source.setApps([appA, appB])
        f.source.setWindows(100, [.fixture(pid: 100, serial: 1), .fixture(pid: 100, serial: 2)])
        f.source.setWindows(200, [.fixture(pid: 200, serial: 1)])
        f.source.setFocused(WindowToken(pid: 100, serial: 1))
        await f.registry.retain()
        #expect(await f.registry.snapshot().first?.pid == 100)

        f.source.setFocused(WindowToken(pid: 200, serial: 1))
        f.source.emit(.focusChanged(200))
        #expect(await waitUntil { await f.registry.snapshot().first?.pid == 200 })
        let snapshot = await f.registry.snapshot()
        #expect(snapshot.count == 3)
        #expect(await f.registry.resolve(snapshot[0].id)?.token == WindowToken(pid: 200, serial: 1))
        await f.registry.release()
    }

    /// A window opened after the initial enumeration is unknown to the source until its app is refreshed.
    @Test func focusChangeToUncachedWindowRefreshesAppAndUpdatesMRU() async {
        let f = await WindowFixture()
        f.source.setApps([appA, appB])
        f.source.setWindows(100, [.fixture(pid: 100, serial: 1)])
        f.source.setFocused(WindowToken(pid: 100, serial: 1))
        await f.registry.retain()
        #expect(await f.registry.snapshot().map(\.pid) == [100])

        // App B opens a window that neither the registry nor the source has seen yet.
        let opened = WindowToken(pid: 200, serial: 7)
        f.source.setWindows(200, [.fixture(pid: 200, serial: 7)])
        f.source.setFocused(nil) // like the AX source: the new window is not in its cache yet
        f.source.setFocusedAfterEnumeration(opened)
        let queriesBefore = f.source.queryCount(200)
        f.source.emit(.focusChanged(200))

        #expect(await waitUntil { await f.registry.snapshot().first?.pid == 200 })
        #expect(f.source.queryCount(200) > queriesBefore)
        let snapshot = await f.registry.snapshot()
        #expect(snapshot.map(\.pid) == [200, 100])
        #expect(await f.registry.resolve(snapshot[0].id)?.token == opened)
        await f.registry.release()
    }

    @Test func closedWindowIsRemovedAndNoLongerResolvable() async {
        let f = await WindowFixture()
        f.source.setApps([appA])
        f.source.setWindows(100, [.fixture(pid: 100, serial: 1), .fixture(pid: 100, serial: 2)])
        await f.registry.retain()
        let events = f.registry.events()
        let gone = await f.registry.snapshot().first!.id

        f.source.setWindows(100, [.fixture(pid: 100, serial: 2)])
        f.source.emit(.windowsChanged(100))
        #expect(await waitUntil { await f.registry.snapshot().count == 1 })
        #expect(await nextElement(from: events) == .removed(gone))
        #expect(await f.registry.resolve(gone) == nil)
        await f.registry.release()
    }

    /// AC-15 (automated part): terminating an app removes its tracked windows without a crash.
    @Test func AC15_appTerminationRemovesItsWindows() async {
        let f = await WindowFixture()
        f.source.setApps([appA, appB])
        f.source.setWindows(100, [.fixture(pid: 100, serial: 1), .fixture(pid: 100, serial: 2)])
        f.source.setWindows(200, [.fixture(pid: 200, serial: 1)])
        await f.registry.retain()
        #expect(await f.registry.snapshot().count == 3)

        f.source.emit(.appTerminated(100))
        #expect(await waitUntil { await f.registry.snapshot().map(\.pid) == [200] })
        await f.registry.release()
    }

    @Test func timeoutKeepsCachedWindowsButAppGoneRemovesThem() async {
        let f = await WindowFixture()
        f.source.setApps([appA])
        f.source.setWindows(100, [.fixture(pid: 100, serial: 1)])
        await f.registry.retain()

        f.source.setFailure(100, .timeout)
        f.source.emit(.windowsChanged(100))
        try? await Task.sleep(for: .milliseconds(80))
        #expect(await f.registry.snapshot().count == 1)

        f.source.setFailure(100, .appGone)
        f.source.emit(.windowsChanged(100))
        #expect(await waitUntil { await f.registry.snapshot().isEmpty })
        await f.registry.release()
    }

    @Test func noWindowsWithoutAccessibilityThenPopulatesOnGrant() async {
        let f = await WindowFixture(granted: false)
        f.source.setApps([appA])
        f.source.setWindows(100, [.fixture(pid: 100, serial: 1)])
        await f.registry.retain()
        #expect(await f.registry.snapshot().isEmpty)

        _ = await f.permissions.refresh() // baseline
        let events = f.registry.events()
        f.checker.grant(.accessibility)
        _ = await f.permissions.refresh()
        let granted = await nextElement(from: events, timeout: .seconds(10))
        if case .added? = granted {} else { Issue.record("Accessibility grant did not publish the window-added event") }
        #expect(await f.registry.snapshot().count == 1)

        f.checker.revoke(.accessibility)
        _ = await f.permissions.refresh()
        let revoked = await nextElement(from: events, timeout: .seconds(10))
        if case .removed? = revoked {} else { Issue.record("Accessibility revocation did not publish the window-removed event") }
        #expect(await f.registry.snapshot().isEmpty)
        await f.registry.release()
    }

    @Test func unchangedRefreshEmitsNothing() async {
        let f = await WindowFixture()
        f.source.setApps([appA])
        f.source.setWindows(100, [.fixture(pid: 100, serial: 1)])
        await f.registry.retain()
        let events = f.registry.events()
        f.source.emit(.windowsChanged(100))
        #expect(await nextElement(from: events, timeout: .milliseconds(150)) == nil)
        await f.registry.release()
    }

    @Test func burstOfChangesIsCoalesced() async {
        let f = await WindowFixture()
        f.source.setApps([appA])
        f.source.setWindows(100, [.fixture(pid: 100, serial: 1)])
        await f.registry.retain()
        let before = f.source.queryCount(100)
        for _ in 0..<50 { f.source.emit(.windowsChanged(100)) }
        try? await Task.sleep(for: .milliseconds(150))
        #expect(f.source.queryCount(100) - before <= 3)
        await f.registry.release()
    }

    @Test func windowIsAssociatedWithItsDisplay() async {
        let f = await WindowFixture()
        f.source.setApps([appA])
        f.source.setWindows(100, [.fixture(pid: 100, serial: 1, frame: CGRect(x: 2000, y: 100, width: 800, height: 600))])
        await f.registry.retain()
        #expect(await f.registry.snapshot().first?.displayID == 2)
        await f.registry.release()
    }

    /// AC-17 support: the registry holds listeners only while retained.
    @Test func listenersExistOnlyWhileRetained() async {
        let f = await WindowFixture()
        await f.registry.retain()
        await f.registry.retain()
        #expect(await waitUntil { f.source.activeSubscriptions == 1 })
        await f.registry.release()
        #expect(f.source.activeSubscriptions == 1)
        await f.registry.release()
        #expect(await waitUntil { f.source.activeSubscriptions == 0 })
        #expect(await f.registry.snapshot().isEmpty)
    }
}
