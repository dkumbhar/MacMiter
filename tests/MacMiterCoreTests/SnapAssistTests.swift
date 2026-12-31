import CoreGraphics
import Testing
@testable import MacMiterCore

@Suite struct SnapAssistTests {
    private let display = DisplayDescriptor.fixture(1, x: -1600, y: -100, w: 1600, h: 1000, scale: 2)

    private func window(_ pid: pid_t, frame: CGRect? = nil, id: WindowID = WindowID(), displayID: DisplayID? = 1,
                        minimized: Bool = false, capabilities: WindowCapabilities = [.focus, .move, .resize]) -> WindowDescriptor {
        WindowDescriptor(id: id, bundleID: nil, pid: pid, title: nil,
                         frame: frame ?? CGRect(x: -1450, y: 100, width: 475, height: 430), displayID: displayID,
                         isMinimized: minimized, capabilities: capabilities)
    }

    @Test func plansComplementaryHalvesAndPreventsPickerForUnsupportedAnchor() throws {
        let settings = SnapSettings(outerMargin: 16, innerGap: 22)
        for side in [SnapHalf.left, .right] {
            let anchor = window(100)
            let plan = try #require(SnapAssistPlan.make(anchor: anchor, side: side, display: display, settings: settings))
            #expect(display.visibleFrame.contains(plan.firstFrame))
            #expect(display.visibleFrame.contains(plan.secondFrame))
            #expect(!plan.firstFrame.intersects(plan.secondFrame))
            let left = side == .left ? plan.firstFrame : plan.secondFrame
            let right = side == .left ? plan.secondFrame : plan.firstFrame
            #expect(right.minX - left.maxX == 22)
            #expect(left.minX == display.visibleFrame.minX + 16)
        }
        #expect(SnapAssistPlan.make(anchor: window(100, minimized: true), side: .left, display: display, settings: settings) == nil)
    }

    @Test func filtersCandidatesAndRejectsChangedAnchorDisplayOrSettingsBeforeSecondMove() throws {
        let anchor = window(100)
        let plan = try #require(SnapAssistPlan.make(anchor: anchor, side: .left, display: display, settings: .defaults))
        let placed = window(anchor.pid, frame: plan.firstFrame, id: anchor.id)
        let a = window(110), b = window(111), offDisplay = window(120, displayID: 2)
        let minimized = window(121, minimized: true), fixed = window(122, capabilities: [.focus])
        let windows = [placed, b, minimized, fixed, offDisplay, a]
        #expect(plan.candidates(in: windows).map(\.id) == [b.id, a.id])
        #expect(plan.followUp(for: a.id, in: windows, display: display, settings: .defaults)
                == .snapExactHalf(.right, display: display, expectedFrame: plan.secondFrame))
        #expect(plan.followUp(for: a.id, in: [anchor, a], display: display, settings: .defaults) == nil)
        #expect(plan.followUp(for: a.id, in: windows, display: nil, settings: .defaults) == nil)
        #expect(plan.followUp(for: a.id, in: windows, display: display, settings: .init(innerGap: 16)) == nil)
        #expect(plan.followUp(for: a.id, in: [placed, b], display: display, settings: .defaults) == nil)
    }

    @Test func exactHalfDoesNotCycleAndRestoreKeepsTheOriginalFrame() async throws {
        let f = await WindowFixture()
        let targetDisplay = try #require(await f.displays.snapshot().first)
        let settings = SnapSettings(outerMargin: 14, innerGap: 18)
        let store = InMemorySnapSettingsStore(initial: settings)
        let raw = RawWindow.fixture(pid: 100, serial: 1)
        f.source.setApps([AppInfo(pid: raw.token.pid, bundleID: "local.Editor")])
        f.source.setWindows(raw.token.pid, [raw])
        await f.registry.retain()
        let target = try #require(await f.registry.snapshot().first)
        let plan = try #require(SnapAssistPlan.make(anchor: target, side: .left, display: targetDisplay, settings: settings))
        let mutator = FakeWindowMutator()
        let actions = WindowActionService(registry: f.registry, displays: f.displays, permissions: f.permissions,
                                          mutator: mutator, settingsStore: store)
        #expect(await actions.perform(plan.firstAction, on: target.id) == .success)
        f.source.setWindows(raw.token.pid, [.fixture(pid: raw.token.pid, serial: raw.token.serial, frame: plan.firstFrame)])
        await f.registry.refresh(pid: raw.token.pid)
        #expect(await actions.perform(plan.firstAction, on: target.id) == .success)
        #expect(mutator.calls == [.setFrame(plan.firstFrame, raw.token), .setFrame(plan.firstFrame, raw.token)])
        #expect(await actions.perform(.snap(.leftHalf), on: target.id) == .success)
        let cycled = SnapGeometry.frame(for: .leftTwoThirds, in: targetDisplay.visibleFrame, scale: targetDisplay.scale, settings: settings)
        #expect(mutator.calls.last == .setFrame(cycled, raw.token))
        #expect(await actions.perform(.restore, on: target.id) == .success)
        #expect(mutator.calls.last == .setFrame(raw.frame, raw.token))
        await f.registry.release()
        await f.displays.stop()
    }

    @Test func exactHalfRejectsStaleGeometryAndPermissionBeforeTouchingWindow() async throws {
        let f = await WindowFixture()
        let targetDisplay = try #require(await f.displays.snapshot().first)
        let raw = RawWindow.fixture(pid: 100, serial: 1)
        f.source.setApps([AppInfo(pid: raw.token.pid, bundleID: nil)])
        f.source.setWindows(raw.token.pid, [raw])
        await f.registry.retain()
        let target = try #require(await f.registry.snapshot().first)
        let plan = try #require(SnapAssistPlan.make(anchor: target, side: .left, display: targetDisplay, settings: .defaults))
        let options = InMemorySnapSettingsStore(initial: SnapSettings(outerMargin: 24))
        let mutator = FakeWindowMutator()
        let actions = WindowActionService(registry: f.registry, displays: f.displays, permissions: f.permissions,
                                          mutator: mutator, settingsStore: options)
        #expect(await actions.perform(plan.firstAction, on: target.id) == .conflict)
        let movedDisplay = DisplayDescriptor.fixture(9, primary: true)
        #expect(await actions.perform(.snapExactHalf(.left, display: movedDisplay, expectedFrame: plan.firstFrame), on: target.id) == .displayUnavailable)
        f.checker.revoke(.accessibility)
        #expect(await actions.perform(plan.firstAction, on: target.id) == .permissionDenied)
        #expect(mutator.calls.isEmpty)
        await f.registry.release()
        await f.displays.stop()
    }

    @Test func movesOnlyTheAnchorAndExplicitlyChosenSecondWindow() async throws {
        let f = await WindowFixture()
        let display = try #require(await f.displays.snapshot().first)
        let pid: pid_t = 100
        let anchor = RawWindow.fixture(pid: pid, serial: 1, title: "A")
        let chosen = RawWindow.fixture(pid: pid, serial: 2, title: "B")
        let untouched = RawWindow.fixture(pid: pid, serial: 3, title: "C")
        f.source.setApps([AppInfo(pid: pid, bundleID: "local.Editor")])
        f.source.setWindows(pid, [anchor, chosen, untouched])
        await f.registry.retain()
        let windows = await f.registry.snapshot()
        let first = try #require(windows.first { $0.title == "A" })
        let second = try #require(windows.first { $0.title == "B" })
        let plan = try #require(SnapAssistPlan.make(anchor: first, side: .right, display: display, settings: .defaults))
        let mutator = FakeWindowMutator()
        let actions = WindowActionService(registry: f.registry, displays: f.displays, permissions: f.permissions, mutator: mutator)
        #expect(await actions.perform(plan.firstAction, on: first.id) == .success)
        #expect(mutator.calls == [.setFrame(plan.firstFrame, anchor.token)])
        f.source.setWindows(pid, [.fixture(pid: pid, serial: 1, title: "A", frame: plan.firstFrame), chosen, untouched])
        await f.registry.refresh(pid: pid)
        let followUp = try #require(await plan.followUp(for: second.id, in: f.registry.snapshot(), display: display, settings: .defaults))
        #expect(await actions.perform(followUp, on: second.id) == .success)
        #expect(mutator.calls == [.setFrame(plan.firstFrame, anchor.token), .setFrame(plan.secondFrame, chosen.token)])
        await f.registry.release()
        await f.displays.stop()
    }

}
