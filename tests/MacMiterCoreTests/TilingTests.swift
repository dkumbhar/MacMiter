import CoreGraphics
import Testing
@testable import MacMiterCore

private actor ObservedBatchActions: WindowActionServiceProtocol {
    let fixture: WindowFixture
    var calls: [WindowID] = []
    var outcomes: [WindowID: WindowActionResult] = [:]
    var outputs: [WindowID: CGRect] = [:]
    init(_ fixture: WindowFixture) { self.fixture = fixture }

    func constrain(_ id: WindowID, to frame: CGRect) { outputs[id] = frame }
    func perform(_ action: WindowAction, on id: WindowID) async -> WindowActionResult {
        guard case .setFrame(let target) = action, let (window, token) = await fixture.registry.resolve(id) else { return .staleWindow }
        calls.append(id)
        let frame = outputs[id] ?? target
        fixture.source.setWindows(window.pid, [.fixture(pid: token.pid, serial: token.serial, frame: frame)])
        await fixture.registry.refresh(pid: window.pid)
        return outcomes[id] ?? .success
    }
}

@Suite struct TilingTests {
    private let display = DisplayDescriptor.fixture(1, x: -1600, y: -300, w: 1600, h: 1000, scale: 2)

    private func windows(_ count: Int) -> [WindowDescriptor] {
        (0..<count).map { index in
            WindowDescriptor(id: WindowID(), bundleID: nil, pid: pid_t(index + 1), title: nil,
                             frame: CGRect(x: -1200, y: -200, width: 400, height: 300), displayID: display.id,
                             isMinimized: false, capabilities: [.move, .resize, .focus])
        }
    }

    @Test(arguments: [2, 3, 4]) func splitLayoutsStayOnTheChosenDisplayWithMarginsAndGaps(_ count: Int) throws {
        let selection = windows(count)
        let plan = try #require(TilingPlan.make(windows: selection, display: display,
                                               settings: SnapSettings(outerMargin: 20, innerGap: 12)))
        #expect(plan.map(\.id) == selection.map(\.id))
        #expect(plan.allSatisfy { $0.display == display && display.visibleFrame.contains($0.target) })
        for i in plan.indices {
            for j in plan.indices where j > i { #expect(plan[i].target.intersection(plan[j].target).isEmpty) }
        }
        #expect(plan.map(\.target.minX).min() == display.visibleFrame.minX + 20)
    }

    @Test func rejectsDuplicatesAndTooFewWindows() {
        let selected = windows(1)
        #expect(TilingPlan.make(windows: selected, display: display, settings: .defaults) == nil)
        #expect(TilingPlan.make(windows: selected + selected, display: display, settings: .defaults) == nil)
    }

    @Test func batchReadbackAndUndoDoNotOverwriteSubsequentUserMoves() async throws {
        let f = await WindowFixture()
        let screens = await f.displays.snapshot()
        let target = try #require(screens.first)
        for pid: pid_t in [11, 12] { f.source.setWindows(pid, [.fixture(pid: pid, serial: 1)]) }
        f.source.setApps([.init(pid: 11, bundleID: nil), .init(pid: 12, bundleID: nil)])
        await f.registry.retain()
        let selected = await f.registry.snapshot().sorted { $0.pid < $1.pid }
        let plan = try #require(TilingPlan.make(windows: selected, display: target, settings: .defaults))
        let actions = ObservedBatchActions(f)
        let executor = VerifiedWindowPlacement(registry: f.registry, displays: f.displays, permissions: f.permissions, actions: actions)
        let different = CGRect(x: 805, y: 70, width: 550, height: 660)
        await actions.constrain(plan[1].id, to: different)
        let result = await executor.apply(plan, topology: screens)
        #expect(result.outcomes == [.placed, .unverified])
        #expect(result.undo.count == 2)
        let userFrame = CGRect(x: 40, y: 60, width: 280, height: 320)
        f.source.setWindows(selected[1].pid, [.fixture(pid: selected[1].pid, serial: 1, frame: userFrame)])
        let undone = await executor.apply(result.undo, topology: screens)
        #expect(undone.outcomes == [.stale, .placed])
        #expect(await actions.calls == [plan[0].id, plan[1].id, plan[0].id])
        await f.registry.release()
        await f.displays.stop()
    }

    @Test func topologyOrPermissionChangePreventsAnyWrites() async throws {
        let f = await WindowFixture()
        let screens = await f.displays.snapshot()
        let target = try #require(screens.first)
        let initial = windows(2).map { PlannedWindowFrame(id: $0.id, original: $0.frame, target: target.visibleFrame, display: target) }
        let actions = ObservedBatchActions(f)
        let executor = VerifiedWindowPlacement(registry: f.registry, displays: f.displays, permissions: f.permissions, actions: actions)
        #expect(await executor.apply(initial, topology: []).outcomes == [.interrupted, .interrupted])
        f.checker.revoke(.accessibility)
        #expect(await executor.apply(initial, topology: screens).outcomes == [.interrupted, .interrupted])
        #expect(await actions.calls.isEmpty)
        await f.displays.stop()
    }
}
