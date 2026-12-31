import CoreGraphics
import Foundation
import Testing
@testable import MacMiterCore

@MainActor
final class FakeSwitcherPresenter: SwitcherPresenting {
    private(set) var shown: [SwitcherState] = []
    private(set) var updated: [SwitcherState] = []
    private(set) var previews: [(id: WindowID, isThumbnail: Bool)] = []
    private(set) var hideCount = 0
    private(set) var isVisible = false

    func show(_ state: SwitcherState) { shown.append(state); isVisible = true }
    func update(_ state: SwitcherState) { updated.append(state) }
    func setPreview(_ preview: WindowPreview, for id: WindowID) { previews.append((id, preview.isThumbnail)) }
    func hide() { hideCount += 1; isVisible = false }

    var lastSelectedTitle: String? { (updated.last ?? shown.last)?.selected?.title }
}

@Suite struct SwitcherStateTests {
    private func windows(_ count: Int) -> [WindowDescriptor] {
        (0..<count).map { descriptor(title: "W\($0)") }
    }

    @Test func forwardStartsOnTheSecondMostRecentWindow() {
        let state = SwitcherState(windows: windows(3))
        #expect(state.selectedIndex == 1)
        #expect(state.selected?.title == "W1")
    }

    @Test func reverseStartsOnTheLeastRecentWindow() {
        #expect(SwitcherState(windows: windows(3), reverse: true).selected?.title == "W2")
    }

    @Test func cyclesForwardAndBackwardWithWrapAround() {
        var state = SwitcherState(windows: windows(3))
        state.advance(forward: true)
        #expect(state.selected?.title == "W2")
        state.advance(forward: true)
        #expect(state.selected?.title == "W0") // wraps
        state.advance(forward: false)
        #expect(state.selected?.title == "W2") // reverse wraps too
    }

    @Test func singleWindowStaysSelected() {
        var state = SwitcherState(windows: windows(1))
        #expect(state.selectedIndex == 0)
        state.advance(forward: true)
        state.advance(forward: false)
        #expect(state.selected?.title == "W0")
    }

    @Test func emptyStateHasNoSelectionAndAdvancingIsSafe() {
        var state = SwitcherState(windows: [])
        state.advance(forward: true)
        #expect(state.isEmpty && state.selected == nil)
    }

    @Test func removingAWindowBeforeTheSelectionKeepsTheSameWindowSelected() {
        let all = windows(4)
        var state = SwitcherState(windows: all) // selected index 1
        state.remove(all[0].id)
        #expect(state.selected?.title == "W1")
    }

    @Test func removingTheSelectedWindowSelectsTheNextOne() {
        let all = windows(4)
        var state = SwitcherState(windows: all)
        state.remove(all[1].id)
        #expect(state.selected?.title == "W2")
    }

    @Test func removingTheSelectedLastWindowWrapsToTheFirst() {
        let all = windows(3)
        var state = SwitcherState(windows: all, reverse: true) // index 2
        state.remove(all[2].id)
        #expect(state.selected?.title == "W0")
    }

    @Test func removingUnknownOrLastWindowIsHandled() {
        let all = windows(1)
        var state = SwitcherState(windows: all)
        state.remove(WindowID())
        #expect(state.windows.count == 1)
        state.remove(all[0].id)
        #expect(state.isEmpty && state.selected == nil)
    }

    @Test func filteringWindowsBySearchQueryFiltersVisibleList() {
        let all = [descriptor(title: "Safari - Apple"), descriptor(title: "Terminal - zsh"), descriptor(title: "Xcode - MacMiter")]
        var state = SwitcherState(windows: all)
        #expect(state.visibleWindows.count == 3)

        state.setFilter("xcode")
        #expect(state.visibleWindows.count == 1)
        #expect(state.selected?.title == "Xcode - MacMiter")

        state.setFilter("")
        #expect(state.visibleWindows.count == 3)
    }

    @Test func footerHintsMatchProfileAndSnappingState() {
        let nativeHints = SwitcherFooterHints.forProfile(.nativeMacPlus, snappingActive: true)
        #expect(nativeHints.nextChord == "⌃`")
        #expect(nativeHints.previousChord == "⇧`")
        #expect(nativeHints.closeChord == "W")
        #expect(nativeHints.cancelChord == "⎋")
        // ⌃← / ⌃→ are not snap chords in Native Mac+ (those use ⌃⌥), so arrows always work in the switcher.
        #expect(nativeHints.allowsArrows)

        let windowsHints = SwitcherFooterHints.forProfile(.windowsFamiliar, snappingActive: true)
        #expect(windowsHints.nextChord == "⌥⇥")
        #expect(windowsHints.previousChord == "⇧⇥")
        #expect(windowsHints.allowsArrows)
    }

    @Test func footerHintsFollowARecordedSwitcherChord() {
        let custom = KeyChord(keyCode: KeyCode.grave, modifiers: [.option])
        let hints = SwitcherFooterHints.forSwitcher(next: custom)
        #expect(hints.nextChord == "⌥`")
        #expect(hints.previousChord == "⇧`")
        #expect(hints.allowsArrows)
    }

    @Test func arrowHintIsHiddenWhenTheHeldModifiersArrowsAreSnapChords() {
        // ⌃⌥ held: ⌃⌥← / ⌃⌥→ are Native snap chords, so the switcher cannot claim them.
        let next = KeyChord(keyCode: KeyCode.grave, modifiers: [.control, .option])
        let snapChords: Set<KeyChord> = [KeyChord(keyCode: KeyCode.leftArrow, modifiers: [.control, .option])]
        #expect(!SwitcherFooterHints.forSwitcher(next: next, snapChords: snapChords).allowsArrows)
        #expect(SwitcherFooterHints.forSwitcher(next: next, snapChords: []).allowsArrows)
    }
}

@Suite struct SwitcherControllerTests {
    static let next = KeyChord(keyCode: KeyCode.tab, modifiers: [.option])
    static let previous = KeyChord(keyCode: KeyCode.tab, modifiers: [.option, .shift])
    static let escape = KeyChord(keyCode: KeyCode.escape, modifiers: [.option])
    static let right = KeyChord(keyCode: KeyCode.rightArrow, modifiers: [.option])
    static let left = KeyChord(keyCode: KeyCode.leftArrow, modifiers: [.option])
    static let close = KeyChord(keyCode: KeyCode.w, modifiers: [.option])

    struct Setup {
        let f: WindowFixture
        let hotkeys: FakeHotKeyBackend
        let modifiers: FakeModifierBackend
        let mutator: FakeWindowMutator
        let shortcuts: ShortcutService
        let controller: SwitcherController
        let presenter: FakeSwitcherPresenter
        let captureBackend: FakeCaptureBackend
        let checker: FakePermissionChecker
    }

    /// Three windows A, B, C of one app; A is focused, so the most-recently-used order is A, B, C.
    private func setup(windowCount: Int = 3, withPreviews: Bool = false, optionHeld: Bool = true) async -> Setup {
        let f = await WindowFixture()
        f.source.setApps([AppInfo(pid: 100, bundleID: "com.example.a")])
        f.source.setWindows(100, ["A", "B", "C"].prefix(windowCount).enumerated().map { index, title in
            RawWindow.fixture(pid: 100, serial: UInt64(index + 1), title: title)
        })
        if windowCount > 0 { f.source.setFocused(WindowToken(pid: 100, serial: 1)) }
        await f.registry.retain() // another module already holds the registry; the controller adds its own lease

        let hotkeys = FakeHotKeyBackend()
        let shortcuts = ShortcutService(backend: hotkeys)
        _ = await shortcuts.register(.switcherNext, chord: Self.next)
        _ = await shortcuts.register(.switcherPrevious, chord: Self.previous)
        let modifiers = FakeModifierBackend()
        modifiers.setHeld(optionHeld ? [.option] : [])
        let mutator = FakeWindowMutator()
        let actions = WindowActionService(
            registry: f.registry, displays: f.displays, permissions: f.permissions, mutator: mutator
        )
        let presenter = FakeSwitcherPresenter()
        let captureBackend = FakeCaptureBackend()
        let checker = FakePermissionChecker(granted: [.accessibility, .screenRecording])
        var previews: CaptureService?
        if withPreviews {
            let service = CaptureService(backend: captureBackend, permissions: PermissionService(checker: checker))
            try? await service.start()
            previews = service
        }
        let controller = SwitcherController(
            shortcuts: shortcuts, input: InputEventService(backend: modifiers), registry: f.registry,
            actions: actions, presenter: presenter, previews: previews
        )
        await controller.start()
        return Setup(
            f: f, hotkeys: hotkeys, modifiers: modifiers, mutator: mutator, shortcuts: shortcuts,
            controller: controller, presenter: presenter, captureBackend: captureBackend, checker: checker
        )
    }

    private func openSession(_ s: Setup, _ chord: KeyChord = SwitcherControllerTests.next) async {
        s.hotkeys.press(chord)
        _ = await waitUntil { await s.controller.isSessionActive }
        _ = await waitUntil { await s.presenter.isVisible }
    }

    private func focusCalls(_ s: Setup) -> [FakeWindowMutator.Call] {
        s.mutator.calls.filter { if case .focus = $0 { true } else { false } }
    }

    /// AC-04 (automated part): three windows, invoke, move to the third, release the modifier.
    @Test func AC04_cycleThenReleaseFocusesTheChosenWindow() async {
        let s = await setup()
        let outcomes = s.controller.outcomes()
        await openSession(s)
        #expect(await s.presenter.shown.first?.selected?.title == "B")

        s.hotkeys.press(Self.next)
        _ = await waitUntil { await s.presenter.lastSelectedTitle == "C" }
        s.modifiers.change(to: []) // user releases ⌥

        let outcome = await nextElement(from: outcomes, timeout: .seconds(2))
        #expect(focusCalls(s) == [.focus(WindowToken(pid: 100, serial: 3))])
        if case .committed(_, let result)? = outcome { #expect(result == .success) } else { Issue.record("no commit: \(String(describing: outcome))") }
        #expect(await !s.controller.isSessionActive)
        #expect(await s.presenter.hideCount == 1)
    }

    @Test func previousChordStartsFromTheLeastRecentWindow() async {
        let s = await setup()
        await openSession(s, Self.previous)
        #expect(await s.presenter.shown.first?.selected?.title == "C")
        s.hotkeys.press(Self.previous)
        _ = await waitUntil { await s.presenter.lastSelectedTitle == "B" }
        s.modifiers.change(to: [])
        _ = await waitUntil { await !s.controller.isSessionActive }
        #expect(focusCalls(s) == [.focus(WindowToken(pid: 100, serial: 2))])
    }

    /// AC-05 (automated part): navigate, cancel, and nothing happens to any window.
    @Test func AC05_cancelTakesNoActionAndReleasesEverything() async {
        let s = await setup()
        let outcomes = s.controller.outcomes()
        await openSession(s)
        s.hotkeys.press(Self.next)
        _ = await waitUntil { await s.presenter.lastSelectedTitle == "C" }
        s.hotkeys.press(Self.escape)

        #expect(await nextElement(from: outcomes, timeout: .seconds(2)) == .cancelled)
        #expect(s.mutator.calls.isEmpty)
        #expect(await !s.controller.isSessionActive)
        #expect(await s.presenter.hideCount == 1)
        // Releasing the modifier afterwards must not trigger a stray focus.
        s.modifiers.change(to: [])
        try? await Task.sleep(for: .milliseconds(50))
        #expect(s.mutator.calls.isEmpty)
    }

    @Test func sessionOnlyHooksExistOnlyWhileTheSwitcherIsOpen() async {
        let s = await setup()
        #expect(!s.modifiers.isRunning)
        #expect(s.hotkeys.activeChords == [Self.next, Self.previous])

        await openSession(s)
        _ = await waitUntil { s.modifiers.isRunning && s.hotkeys.activeCount == 6 }
        #expect(s.modifiers.isRunning)
        #expect(s.hotkeys.activeChords == [Self.next, Self.previous, Self.escape, Self.left, Self.right, Self.close])

        s.hotkeys.press(Self.escape)
        _ = await waitUntil { await !s.controller.isSessionActive && !s.modifiers.isRunning }
        #expect(!s.modifiers.isRunning)
        #expect(s.hotkeys.activeChords == [Self.next, Self.previous]) // session bindings released
    }

    @Test func arrowKeysMoveTheSelection() async {
        let s = await setup()
        await openSession(s) // B
        _ = await waitUntil { s.hotkeys.activeChords.contains(Self.right) }
        s.hotkeys.press(Self.right)
        _ = await waitUntil { await s.presenter.lastSelectedTitle == "C" }
        s.hotkeys.press(Self.left)
        _ = await waitUntil { await s.presenter.lastSelectedTitle == "B" }
        #expect(await s.presenter.lastSelectedTitle == "B")
    }

    @Test func aQuickTapThatAlreadyReleasedTheModifierSwitchesToTheNextWindow() async {
        let s = await setup(optionHeld: false)
        s.hotkeys.press(Self.next)
        _ = await waitUntil { !s.mutator.calls.isEmpty }
        #expect(focusCalls(s) == [.focus(WindowToken(pid: 100, serial: 2))])
        #expect(await !s.controller.isSessionActive)
        #expect(!s.modifiers.isRunning)
    }

    @Test func releasingAnUnrelatedModifierDoesNotCommit() async {
        let s = await setup()
        s.modifiers.setHeld([.option, .shift])
        await openSession(s, Self.previous)
        s.modifiers.change(to: [.option]) // shift released, option still held
        try? await Task.sleep(for: .milliseconds(50))
        #expect(await s.controller.isSessionActive)
        #expect(s.mutator.calls.isEmpty)
        s.modifiers.change(to: [])
        _ = await waitUntil { await !s.controller.isSessionActive }
    }

    @Test func noWindowsReportsNothingToSwitchTo() async {
        let s = await setup(windowCount: 0)
        let outcomes = s.controller.outcomes()
        s.hotkeys.press(Self.next)
        #expect(await nextElement(from: outcomes, timeout: .seconds(2)) == .noWindows)
        #expect(await !s.controller.isSessionActive)
        #expect(!s.modifiers.isRunning)
        #expect(await s.presenter.shown.isEmpty)
    }

    @Test func aWindowClosedDuringTheSessionDisappearsFromIt() async {
        let s = await setup()
        await openSession(s) // B selected
        s.f.source.setWindows(100, [
            RawWindow.fixture(pid: 100, serial: 1, title: "A"), RawWindow.fixture(pid: 100, serial: 3, title: "C"),
        ])
        s.f.source.emit(.windowsChanged(100))
        _ = await waitUntil { await s.presenter.updated.last?.windows.count == 2 }
        #expect(await s.presenter.updated.last?.windows.map(\.title) == ["A", "C"])
        #expect(await s.presenter.lastSelectedTitle == "C") // the next window took B's place
    }

    @Test func pressingCloseClosesTheSelectedWindow() async {
        let s = await setup()
        await openSession(s) // B selected
        _ = await waitUntil { s.hotkeys.activeChords.contains(Self.close) }
        s.hotkeys.press(Self.close)
        _ = await waitUntil { s.mutator.calls.contains { if case .close = $0 { return true } else { return false } } }
        #expect(s.mutator.calls.contains { if case .close(let token) = $0 { return token == WindowToken(pid: 100, serial: 2) } else { return false } })
    }

    @Test func closingEveryWindowEndsTheSessionWithoutAction() async {
        let s = await setup()
        let outcomes = s.controller.outcomes()
        await openSession(s)
        s.f.source.setWindows(100, [])
        s.f.source.emit(.windowsChanged(100))
        #expect(await nextElement(from: outcomes, timeout: .seconds(2)) == .noWindows)
        #expect(s.mutator.calls.isEmpty)
        #expect(!s.modifiers.isRunning)
    }

    @Test func failedFocusIsReportedNotHidden() async {
        let s = await setup()
        let outcomes = s.controller.outcomes()
        s.mutator.willReturn(.timeout)
        await openSession(s)
        s.modifiers.change(to: [])
        if case .committed(_, let result)? = await nextElement(from: outcomes, timeout: .seconds(2)) {
            #expect(result == .timeout)
        } else {
            Issue.record("expected a committed outcome carrying the failure")
        }
    }

    @Test func stoppingDuringASessionCancelsItAndReleasesEveryHook() async {
        let s = await setup()
        await openSession(s)
        await s.controller.stop()
        #expect(s.mutator.calls.isEmpty)
        #expect(!s.modifiers.isRunning)
        #expect(s.hotkeys.activeChords == [Self.next, Self.previous]) // only the profile-owned bindings remain
        #expect(await !s.presenter.isVisible)
        // A stopped controller ignores the chord.
        s.hotkeys.press(Self.next)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(await !s.controller.isSessionActive)
    }

    @Test func stoppingTwiceOrStartingTwiceIsHarmless() async {
        let s = await setup()
        await s.controller.start() // second start is a no-op
        await s.controller.stop()
        await s.controller.stop()
        await openSession(s) // stopped: no session
        #expect(await !s.controller.isSessionActive)
    }

    /// Previews are requested for the selected window only, never for all windows at once.
    @Test func previewsAreRequestedOnlyForTheSelectedWindow() async {
        let s = await setup(withPreviews: true)
        await openSession(s) // B
        _ = await waitUntil { await s.presenter.previews.count == 1 }
        #expect(s.captureBackend.captureCount == 1)
        #expect(await s.presenter.previews.first?.isThumbnail == true)

        s.hotkeys.press(Self.next) // C
        _ = await waitUntil { await s.presenter.previews.count == 2 }
        #expect(s.captureBackend.captureCount == 2)
    }

    @Test func withoutScreenRecordingThePresenterGetsAFallbackNotAThumbnail() async {
        let s = await setup(withPreviews: true)
        s.checker.revoke(.screenRecording)
        await openSession(s)
        _ = await waitUntil { await s.presenter.previews.count == 1 }
        #expect(await s.presenter.previews.first?.isThumbnail == false)
        #expect(s.captureBackend.captureCount == 0)
    }
}
