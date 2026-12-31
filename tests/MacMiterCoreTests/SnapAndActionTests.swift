import CoreGraphics
import Foundation
import Testing
@testable import MacMiterCore

@Suite struct SnapGeometryTests {
    let visible = CGRect(x: 0, y: 25, width: 1440, height: 875) // menu bar inset at top

    @Test func halvesTileTheVisibleFrameExactly() {
        let left = SnapGeometry.frame(for: .leftHalf, in: visible, scale: 2)
        let right = SnapGeometry.frame(for: .rightHalf, in: visible, scale: 2)
        #expect(left == CGRect(x: 0, y: 25, width: 720, height: 875))
        #expect(right == CGRect(x: 720, y: 25, width: 720, height: 875))
        #expect(left.maxX == right.minX)
        #expect(right.maxX == visible.maxX)
    }

    @Test func oddWidthHasNoGapOrOverlapAtAnyScale() {
        for scale in [1.0, 2.0, 3.0] as [CGFloat] {
            let area = CGRect(x: 0, y: 0, width: 1001, height: 700)
            let left = SnapGeometry.frame(for: .leftHalf, in: area, scale: scale)
            let right = SnapGeometry.frame(for: .rightHalf, in: area, scale: scale)
            #expect(left.maxX == right.minX)
            #expect(right.maxX == area.maxX)
            // Edges fall on device pixels.
            #expect((left.maxX * scale).rounded() == left.maxX * scale)
        }
    }

    @Test func quadrantsCoverTheArea() {
        let area = CGRect(x: 0, y: 25, width: 1441, height: 875)
        let quads = [SnapPosition.topLeft, .topRight, .bottomLeft, .bottomRight].map {
            SnapGeometry.frame(for: $0, in: area, scale: 2)
        }
        let area2 = quads.reduce(0) { $0 + $1.width * $1.height }
        #expect(area2 == area.width * area.height)
        #expect(quads.allSatisfy { area.contains($0) })
        #expect(SnapGeometry.frame(for: .topLeft, in: area, scale: 2).minY == area.minY)
        #expect(SnapGeometry.frame(for: .bottomRight, in: area, scale: 2).maxY == area.maxY)
    }

    @Test func negativeOriginsAreSupported() {
        let leftMonitor = CGRect(x: -1920, y: -180, width: 1920, height: 1055)
        let r = SnapGeometry.frame(for: .rightHalf, in: leftMonitor, scale: 1)
        #expect(r == CGRect(x: -960, y: -180, width: 960, height: 1055))
        #expect(leftMonitor.contains(r))
    }

    @Test func maximizeEqualsVisibleFrame() {
        #expect(SnapGeometry.frame(for: .maximize, in: visible, scale: 2) == visible)
    }

    /// Center: 3/4 width x 4/5 height. Almost maximize: 9/10 x 9/10. Both centered, origin on device pixels.
    @Test func centerIsThreeQuartersByFourFifthsCentered() {
        let frame = SnapGeometry.frame(for: .center, in: visible, scale: 2)
        #expect(frame == CGRect(x: 180, y: 112.5, width: 1080, height: 700))
        #expect(visible.contains(frame))
    }

    @Test func almostMaximizeIsNinetyPercentCentered() {
        let frame = SnapGeometry.frame(for: .almostMaximize, in: visible, scale: 2)
        #expect(frame == CGRect(x: 72, y: 68.5, width: 1296, height: 787.5))
        #expect(visible.contains(frame))
    }

    @Test func centeredPositionsStayPixelAlignedAndInsideAtAnyScaleAndOrigin() {
        let areas = [
            CGRect(x: 0, y: 25, width: 1441, height: 875),
            CGRect(x: -1920, y: -180, width: 1919, height: 1055),
            CGRect(x: 3, y: 7, width: 1001, height: 701),
        ]
        for area in areas {
            for scale in [1.0, 2.0, 3.0] as [CGFloat] {
                for position in [SnapPosition.center, .almostMaximize] {
                    let frame = SnapGeometry.frame(for: position, in: area, scale: scale)
                    #expect(area.contains(frame), "\(position) \(area) @\(scale)")
                    for edge in [frame.minX, frame.minY, frame.width, frame.height] {
                        #expect(abs(edge * scale - (edge * scale).rounded()) < 1e-6, "\(position) \(area) @\(scale)")
                    }
                    // Centered to within one device pixel on each axis.
                    #expect(abs((frame.minX - area.minX) - (area.maxX - frame.maxX)) <= 1 / scale + 1e-9)
                    #expect(abs((frame.minY - area.minY) - (area.maxY - frame.maxY)) <= 1 / scale + 1e-9)
                }
            }
        }
    }

    @Test func everySnapPositionHasAFrameInsideTheVisibleArea() {
        for position in SnapPosition.allCases {
            #expect(visible.contains(SnapGeometry.frame(for: position, in: visible, scale: 2)), "\(position)")
        }
    }

    @Test func clampShrinksAndShiftsIntoVisibleArea() {
        let area = CGRect(x: 0, y: 25, width: 1440, height: 875)
        #expect(SnapGeometry.clamped(CGRect(x: 1300, y: 800, width: 400, height: 300), to: area)
            == CGRect(x: 1040, y: 600, width: 400, height: 300))
        #expect(SnapGeometry.clamped(CGRect(x: -50, y: -50, width: 3000, height: 2000), to: area) == area)
        let inside = CGRect(x: 100, y: 100, width: 500, height: 400)
        #expect(SnapGeometry.clamped(inside, to: area) == inside)
    }
}

/// Records mutations instead of touching real windows.
final class FakeWindowMutator: WindowMutating, @unchecked Sendable {
    enum Call: Equatable { case setFrame(CGRect, WindowToken), focus(WindowToken), close(WindowToken) }
    private let lock = NSLock()
    private var recorded: [Call] = []
    private var nextResult: WindowActionResult = .success

    var calls: [Call] { lock.withLock { recorded } }
    func willReturn(_ result: WindowActionResult) { lock.withLock { nextResult = result } }

    func setFrame(_ frame: CGRect, of token: WindowToken) async -> WindowActionResult {
        lock.withLock { recorded.append(.setFrame(frame, token)); return nextResult }
    }
    func focus(_ token: WindowToken) async -> WindowActionResult {
        lock.withLock { recorded.append(.focus(token)); return nextResult }
    }
    func close(_ token: WindowToken) async -> WindowActionResult {
        lock.withLock { recorded.append(.close(token)); return nextResult }
    }
}

@Suite struct WindowActionServiceTests {
    struct Setup {
        let f: WindowFixture
        let mutator: FakeWindowMutator
        let service: WindowActionService
        let id: WindowID
        let token = WindowToken(pid: 100, serial: 1)
    }

    private func setup(
        frame: CGRect = CGRect(x: 100, y: 100, width: 800, height: 600),
        capabilities: WindowCapabilities = [.focus, .move, .resize, .close],
        granted: Bool = true, minimized: Bool = false, settings: SnapSettings? = nil
    ) async -> Setup {
        let f = await WindowFixture(granted: granted)
        f.source.setApps([AppInfo(pid: 100, bundleID: "com.example.a")])
        f.source.setWindows(100, [RawWindow(
            token: WindowToken(pid: 100, serial: 1), title: "W", frame: frame, isMinimized: minimized,
            isEligible: true, capabilities: capabilities
        )])
        await f.registry.retain()
        let id = await f.registry.snapshot().first?.id ?? WindowID()
        let mutator = FakeWindowMutator()
        let service = WindowActionService(
            registry: f.registry, displays: f.displays, permissions: f.permissions, mutator: mutator,
            settingsStore: settings.map { InMemorySnapSettingsStore(initial: $0) }
        )
        return Setup(f: f, mutator: mutator, service: service, id: id)
    }

    /// AC-06 (automated part): snap left, quadrant, maximize, restore.
    @Test func AC06_snapThenRestoreReturnsOriginalFrame() async {
        let s = await setup()
        let original = CGRect(x: 100, y: 100, width: 800, height: 600)
        // Display 1 visible frame from the fixture: y 25..900, 1440 wide.
        #expect(await s.service.perform(.snap(.leftHalf), on: s.id) == .success)
        #expect(await s.service.perform(.snap(.topRight), on: s.id) == .success)
        #expect(await s.service.perform(.snap(.maximize), on: s.id) == .success)

        let frames = s.mutator.calls.compactMap { call -> CGRect? in
            if case .setFrame(let r, _) = call { return r } else { return nil }
        }
        let visible = CGRect(x: 0, y: 25, width: 1440, height: 875)
        #expect(frames.count == 3)
        #expect(frames.allSatisfy { visible.contains($0) })
        #expect(frames[0] == CGRect(x: 0, y: 25, width: 720, height: 875))
        #expect(frames[2] == visible)

        #expect(await s.service.perform(.restore, on: s.id) == .success)
        guard case .setFrame(let restored, _)? = s.mutator.calls.last else { Issue.record("no restore call"); return }
        #expect(restored == original) // the first frame is remembered, not the intermediate snaps
    }

    @Test func leftHalfSnapCyclesToTwoThirdsAndOneThird() async {
        let s = await setup()
        #expect(await s.service.perform(.snap(.leftHalf), on: s.id) == .success)
        guard case .setFrame(let frame1, _)? = s.mutator.calls.last else { Issue.record("no first snap"); return }
        #expect(frame1.width == 720) // 1/2

        // Update the source fixture frame to match what mutator set
        s.f.source.setWindows(100, [RawWindow(
            token: WindowToken(pid: 100, serial: 1), title: "W", frame: frame1, isMinimized: false,
            isEligible: true, capabilities: [.move, .resize, .focus, .close]
        )])
        s.f.source.emit(.windowsChanged(100))
        _ = await waitUntil { (await s.f.registry.resolve(s.id))?.descriptor.frame == frame1 }

        #expect(await s.service.perform(.snap(.leftHalf), on: s.id) == .success)
        guard case .setFrame(let frame2, _)? = s.mutator.calls.last else { Issue.record("no second snap"); return }
        #expect(frame2.width == 960) // 2/3 of 1440
    }

    @Test(arguments: [
        [SnapPosition.leftHalf, .leftTwoThirds, .leftThird],
        [SnapPosition.rightHalf, .rightTwoThirds, .rightThird],
    ]) func halfSnapCyclesWithConfiguredMarginsAndGaps(_ stages: [SnapPosition]) async throws {
        let settings = SnapSettings(outerMargin: 24, innerGap: 16)
        let s = await setup(settings: settings)
        let display = try #require(await s.f.displays.snapshot().first)
        let half = try #require(stages.first)
        for position in stages + [half] {
            let expected = SnapGeometry.frame(for: position, in: display.visibleFrame, scale: display.scale, settings: settings)
            #expect(await s.service.perform(.snap(half), on: s.id) == .success)
            #expect(s.mutator.calls.last == .setFrame(expected, s.token))
            guard case .setFrame(let actual, _)? = s.mutator.calls.last else { return }
            s.f.source.setWindows(s.token.pid, [RawWindow(
                token: s.token, title: "W", frame: actual, isMinimized: false,
                isEligible: true, capabilities: [.move, .resize, .focus, .close]
            )])
            await s.f.registry.refresh(pid: s.token.pid)
        }
        await s.f.registry.release()
    }

    @Test func restoreWithoutPriorSnapIsUnsupported() async {
        let s = await setup()
        #expect(await s.service.perform(.restore, on: s.id) == .unsupportedOperation)
        #expect(s.mutator.calls.isEmpty)
    }

    @Test func staleWindowIsReportedWithoutTouchingAnything() async {
        let s = await setup()
        s.f.source.setWindows(100, [])
        s.f.source.emit(.windowsChanged(100))
        #expect(await waitUntil { await s.f.registry.snapshot().isEmpty })
        #expect(await s.service.perform(.snap(.leftHalf), on: s.id) == .staleWindow)
        #expect(s.mutator.calls.isEmpty)
    }

    @Test func permissionRevokedBlocksEveryAction() async {
        let s = await setup()
        s.f.checker.revoke(.accessibility)
        #expect(await s.service.perform(.focus, on: s.id) == .permissionDenied)
        #expect(s.mutator.calls.isEmpty)
    }

    @Test func missingCapabilityIsUnsupported() async {
        let s = await setup(capabilities: [.focus])
        #expect(await s.service.perform(.snap(.leftHalf), on: s.id) == .unsupportedOperation)
        #expect(await s.service.perform(.close, on: s.id) == .unsupportedOperation)
        #expect(s.mutator.calls.isEmpty)
    }

    @Test func minimizedWindowIsNotSnapped() async {
        let s = await setup(minimized: true)
        #expect(await s.service.perform(.snap(.leftHalf), on: s.id) == .unsupportedOperation)
    }

    @Test func focusAndCloseAreForwardedToTheMutator() async {
        let s = await setup()
        #expect(await s.service.perform(.focus, on: s.id) == .success)
        #expect(await s.service.perform(.close, on: s.id) == .success)
        #expect(s.mutator.calls == [.focus(s.token), .close(s.token)])
    }

    @Test func mutatorFailureIsReturnedAndOriginalFrameNotRemembered() async {
        let s = await setup()
        s.mutator.willReturn(.timeout)
        #expect(await s.service.perform(.snap(.leftHalf), on: s.id) == .timeout)
        s.mutator.willReturn(.success)
        // A failed snap must not leave a saved frame behind.
        #expect(await s.service.perform(.restore, on: s.id) == .unsupportedOperation)
    }

    /// AC-07 (automated part): snap on an external display, unplug it, window stays recoverable.
    @Test func AC07_unpluggedDisplayWindowIsRecoverable() async {
        let onExternal = CGRect(x: 2000, y: 200, width: 800, height: 600)
        let s = await setup(frame: onExternal)
        #expect(await s.service.perform(.snap(.rightHalf), on: s.id) == .success)
        guard case .setFrame(let snapped, _)? = s.mutator.calls.last else { Issue.record("no call"); return }
        #expect(CGRect(x: 1440, y: 0, width: 2560, height: 1440).contains(snapped)) // on display 2

        // Unplug display 2 by replacing the registry's provider contents.
        let provider = FakeDisplayProvider([.fixture(1, primary: true)])
        let registry = DisplayRegistry(provider: provider)
        await registry.start()
        let service = WindowActionService(
            registry: s.f.registry, displays: registry, permissions: s.f.permissions, mutator: s.mutator
        )
        // The fake source still reports the original external-display frame, as macOS would right after unplug.
        #expect(await service.perform(.snap(.leftHalf), on: s.id) == .success)
        guard case .setFrame(let onlyDisplay, _)? = s.mutator.calls.last else { Issue.record("no call"); return }
        #expect(CGRect(x: 0, y: 25, width: 1440, height: 875).contains(onlyDisplay))

        #expect(await service.perform(.restore, on: s.id) == .success)
        guard case .setFrame(let recovered, _)? = s.mutator.calls.last else { Issue.record("no call"); return }
        #expect(CGRect(x: 0, y: 25, width: 1440, height: 875).contains(recovered)) // clamped onto the remaining display
    }

    @Test func noDisplaysReportsDisplayUnavailable() async {
        let s = await setup()
        let empty = DisplayRegistry(provider: FakeDisplayProvider([]))
        await empty.start()
        let service = WindowActionService(
            registry: s.f.registry, displays: empty, permissions: s.f.permissions, mutator: s.mutator
        )
        #expect(await service.perform(.snap(.leftHalf), on: s.id) == .displayUnavailable)
        #expect(s.mutator.calls.isEmpty)
    }

    @Test func setFrameClampsToNearestDisplayAndChecksPermissionsAndCapabilities() async {
        // Clamps oversized/offscreen frame to nearest display (display 2 visibleFrame: 1440, 25, 2560, 1415)
        let s = await setup()
        let offscreen = CGRect(x: 5000, y: 1600, width: 600, height: 400)
        #expect(await s.service.perform(.setFrame(offscreen), on: s.id) == .success)
        #expect(s.mutator.calls == [.setFrame(CGRect(x: 3400, y: 1040, width: 600, height: 400), s.token)])

        // Denied permission
        let denied = await setup(granted: false)
        #expect(await denied.service.perform(.setFrame(CGRect(x: 0, y: 25, width: 500, height: 500)), on: denied.id) == .permissionDenied)
        #expect(denied.mutator.calls.isEmpty)

        // Minimized window
        let minimized = await setup(minimized: true)
        #expect(await minimized.service.perform(.setFrame(CGRect(x: 0, y: 25, width: 500, height: 500)), on: minimized.id) == .unsupportedOperation)
        #expect(minimized.mutator.calls.isEmpty)

        // Missing resize capability
        let noResize = await setup(capabilities: [.move])
        #expect(await noResize.service.perform(.setFrame(CGRect(x: 0, y: 25, width: 500, height: 500)), on: noResize.id) == .unsupportedOperation)
        #expect(noResize.mutator.calls.isEmpty)
    }
}

@Suite struct ExpandedSnapActionTests {
    struct Setup {
        let f: WindowFixture
        let hotkeys: FakeHotKeyBackend
        let mutator: FakeWindowMutator
        let snapping: SnappingModule
    }

    private func setup(windows: [RawWindow]? = nil) async -> Setup {
        let f = await WindowFixture()
        f.source.setApps([AppInfo(pid: 100, bundleID: "com.example.a")])
        let list = windows ?? [RawWindow.fixture(pid: 100, serial: 1, title: "A")]
        f.source.setWindows(100, list)
        f.source.setFocused(list.first?.token)
        let hotkeys = FakeHotKeyBackend()
        let shortcuts = ShortcutService(backend: hotkeys)
        let mutator = FakeWindowMutator()
        let actions = WindowActionService(
            registry: f.registry, displays: f.displays, permissions: f.permissions, mutator: mutator
        )
        let profile = ProfileService(shortcuts: shortcuts, store: InMemoryProfileStore())
        await profile.load()
        let snapping = SnappingModule(shortcuts: shortcuts, registry: f.registry, actions: actions, profile: profile)
        return Setup(f: f, hotkeys: hotkeys, mutator: mutator, snapping: snapping)
    }

    private func frames(_ s: Setup) -> [CGRect] {
        s.mutator.calls.compactMap { if case .setFrame(let frame, _) = $0 { frame } else { nil } }
    }

    /// Display 1 in the fixture: visible frame y 25..900, 1440 wide, scale 2.
    @Test func performOnFrontmostSnapsCenterAndAlmostMaximize() async throws {
        let s = await setup()
        try await s.snapping.start()
        #expect(await s.snapping.performOnFrontmost(.snap(.center)) == .success)
        #expect(await s.snapping.performOnFrontmost(.snap(.almostMaximize)) == .success)
        #expect(frames(s) == [
            CGRect(x: 180, y: 112.5, width: 1080, height: 700),
            CGRect(x: 72, y: 68.5, width: 1296, height: 787.5),
        ])
        await s.snapping.stop()
    }

    @Test func performOnFrontmostRestoresTheOriginalFrame() async throws {
        let s = await setup()
        try await s.snapping.start()
        #expect(await s.snapping.performOnFrontmost(.snap(.center)) == .success)
        #expect(await s.snapping.performOnFrontmost(.restore) == .success)
        #expect(frames(s).last == CGRect(x: 100, y: 100, width: 800, height: 600))
        await s.snapping.stop()
    }

    @Test func performOnFrontmostIsANoOpWhileSnappingIsOff() async {
        let s = await setup()
        #expect(await s.snapping.performOnFrontmost(.snap(.center)) == nil)
        #expect(s.mutator.calls.isEmpty)
    }

    @Test func performOnFrontmostIgnoresMinimizedOnlyAndEmptyWindowLists() async throws {
        let minimized = await setup(windows: [RawWindow.fixture(pid: 100, serial: 1, minimized: true)])
        try await minimized.snapping.start()
        #expect(await minimized.snapping.performOnFrontmost(.snap(.center)) == nil)
        #expect(minimized.mutator.calls.isEmpty)
        await minimized.snapping.stop()

        let empty = await setup(windows: [])
        try await empty.snapping.start()
        #expect(await empty.snapping.performOnFrontmost(.snap(.center)) == nil)
        #expect(empty.mutator.calls.isEmpty)
        await empty.snapping.stop()
    }

    @Test func performOnFrontmostSurfacesTheTypedResultWithoutRetrying() async throws {
        let s = await setup()
        try await s.snapping.start()
        s.mutator.willReturn(.timeout)
        #expect(await s.snapping.performOnFrontmost(.snap(.center)) == .timeout)
        #expect(frames(s).count == 1)
        await s.snapping.stop()
    }

    /// The fixture has two displays; the window starts on display 1 and moves to display 2.
    @Test func displayMoveRunsThroughTheModule() async throws {
        let s = await setup()
        try await s.snapping.start()
        #expect(await s.snapping.performOnFrontmost(.moveToNextDisplay) == .success)
        #expect(CGRect(x: 1440, y: 0, width: 2560, height: 1440).contains(frames(s)[0]))
        await s.snapping.stop()
    }

    @Test func newChordsSnapTheFrontmostWindowThroughTheModule() async throws {
        let s = await setup()
        try await s.snapping.start()
        func chord(_ id: BindingID) -> KeyChord { ProfileCatalog.bindings(for: .nativeMacPlus).first { $0.id == id }!.chord }

        s.hotkeys.press(chord(.snapCenter))
        _ = await waitUntil { frames(s).count == 1 }
        s.hotkeys.press(chord(.snapAlmostMaximize))
        _ = await waitUntil { frames(s).count == 2 }
        s.hotkeys.press(chord(.snapTopHalf))
        _ = await waitUntil { frames(s).count == 3 }
        #expect(frames(s)[0] == CGRect(x: 180, y: 112.5, width: 1080, height: 700))
        #expect(frames(s)[1] == CGRect(x: 72, y: 68.5, width: 1296, height: 787.5))
        #expect(frames(s)[2] == CGRect(x: 0, y: 25, width: 1440, height: 437.5))
        await s.snapping.stop()
    }
}
