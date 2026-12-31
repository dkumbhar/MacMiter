import Foundation
import Testing
@testable import MacMiterCore

final class FakeHotKeyBackend: HotKeyBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var registered: [UInt32: KeyChord] = [:]
    private var rejected: Set<KeyChord> = []
    private var handler: (@Sendable (UInt32) -> Void)?

    var activeChords: Set<KeyChord> { lock.withLock { Set(registered.values) } }
    var activeCount: Int { lock.withLock { registered.count } }
    func rejectFromOS(_ chord: KeyChord) { lock.withLock { _ = rejected.insert(chord) } }

    func register(_ chord: KeyChord, token: UInt32) -> Bool {
        lock.withLock {
            if rejected.contains(chord) || registered.values.contains(chord) { return false }
            registered[token] = chord
            return true
        }
    }
    func unregister(token: UInt32) { lock.withLock { registered[token] = nil } }
    func setPressHandler(_ handler: @escaping @Sendable (UInt32) -> Void) { lock.withLock { self.handler = handler } }

    /// Simulates the user pressing a registered chord.
    func press(_ chord: KeyChord) {
        let (token, handler) = lock.withLock { (registered.first { $0.value == chord }?.key, self.handler) }
        if let token { handler?(token) }
    }
}

final class FakeModifierBackend: ModifierMonitorBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var handler: (@Sendable (ModifierSet) -> Void)?
    private(set) var startCount = 0
    private(set) var stopCount = 0
    private var held: ModifierSet = []

    var isRunning: Bool { lock.withLock { handler != nil } }
    func start(_ handler: @escaping @Sendable (ModifierSet) -> Void) {
        lock.withLock { self.handler = handler; startCount += 1 }
    }
    func stop() { lock.withLock { handler = nil; stopCount += 1 } }
    func currentModifiers() -> ModifierSet { lock.withLock { held } }
    func setHeld(_ new: ModifierSet) { lock.withLock { held = new } }
    func change(to new: ModifierSet) {
        let h = lock.withLock { held = new; return handler }
        h?(new)
    }
}

@Suite struct ShortcutConflictTests {
    let ctrlOptLeft = KeyChord(keyCode: KeyCode.leftArrow, modifiers: [.control, .option])
    let ctrlOptRight = KeyChord(keyCode: KeyCode.rightArrow, modifiers: [.control, .option])

    private func make() -> (ShortcutService, FakeHotKeyBackend) {
        let backend = FakeHotKeyBackend()
        return (ShortcutService(backend: backend), backend)
    }

    @Test func validChordIsRegistered() async {
        let (service, backend) = make()
        #expect(await service.register(.snapLeftHalf, chord: ctrlOptLeft) == .registered)
        #expect(backend.activeChords == [ctrlOptLeft])
        #expect(await service.chord(for: .snapLeftHalf) == ctrlOptLeft)
    }

    /// AC-14 (automated part): a duplicate chord is reported and the invalid binding is not installed.
    @Test func AC14_duplicateChordIsRejectedAndNotInstalled() async {
        let (service, backend) = make()
        _ = await service.register(.snapLeftHalf, chord: ctrlOptLeft)
        #expect(await service.register(.snapRightHalf, chord: ctrlOptLeft) == .conflict(with: .snapLeftHalf))
        #expect(await service.chord(for: .snapRightHalf) == nil)
        #expect(backend.activeCount == 1)
    }

    @Test func AC14_reservedSystemShortcutsAreRejected() async {
        let (service, backend) = make()
        let cmdTab = KeyChord(keyCode: KeyCode.tab, modifiers: [.command])
        let cmdQ = KeyChord(keyCode: KeyCode.q, modifiers: [.command])
        let spotlight = KeyChord(keyCode: KeyCode.space, modifiers: [.command])
        #expect(await service.register(.switcherNext, chord: cmdTab) == .reserved)
        #expect(await service.register(.switcherNext, chord: cmdQ) == .reserved)
        #expect(await service.register(.switcherNext, chord: spotlight) == .reserved)
        #expect(backend.activeCount == 0)
    }

    @Test func chordsWithoutAnActionModifierAreInvalid() async {
        let (service, backend) = make()
        #expect(await service.register(.snapMaximize, chord: KeyChord(keyCode: KeyCode.returnKey, modifiers: [])) == .invalid)
        #expect(await service.register(.snapMaximize, chord: KeyChord(keyCode: KeyCode.returnKey, modifiers: [.shift])) == .invalid)
        #expect(backend.activeCount == 0)
    }

    @Test func osRefusalIsReportedAndNotRecorded() async {
        let (service, backend) = make()
        backend.rejectFromOS(ctrlOptLeft)
        #expect(await service.register(.snapLeftHalf, chord: ctrlOptLeft) == .systemRejected)
        #expect(await service.chord(for: .snapLeftHalf) == nil)
    }

    @Test func reRegisteringSameChordIsANoOp() async {
        let (service, backend) = make()
        _ = await service.register(.snapLeftHalf, chord: ctrlOptLeft)
        #expect(await service.register(.snapLeftHalf, chord: ctrlOptLeft) == .registered)
        #expect(backend.activeCount == 1)
    }

    @Test func changingAChordReplacesTheOldOneAndFailureKeepsTheOld() async {
        let (service, backend) = make()
        _ = await service.register(.snapLeftHalf, chord: ctrlOptLeft)
        #expect(await service.register(.snapLeftHalf, chord: ctrlOptRight) == .registered)
        #expect(backend.activeChords == [ctrlOptRight])

        backend.rejectFromOS(ctrlOptLeft)
        #expect(await service.register(.snapLeftHalf, chord: ctrlOptLeft) == .systemRejected)
        #expect(backend.activeChords == [ctrlOptRight]) // old binding still works
        #expect(await service.chord(for: .snapLeftHalf) == ctrlOptRight)
    }

    @Test func unregisterReleasesTheChordForReuse() async {
        let (service, backend) = make()
        _ = await service.register(.snapLeftHalf, chord: ctrlOptLeft)
        await service.unregister(.snapLeftHalf)
        #expect(backend.activeCount == 0)
        #expect(await service.register(.snapRightHalf, chord: ctrlOptLeft) == .registered)
    }

    @Test func pressIsDeliveredToSubscribersByBindingID() async {
        let (service, backend) = make()
        _ = await service.register(.snapLeftHalf, chord: ctrlOptLeft)
        let events = await service.events()
        backend.press(ctrlOptLeft)
        #expect(await nextElement(from: events) == .snapLeftHalf)
    }

    /// AC-17 support: shutting down leaves no hotkey behind.
    @Test func shutdownUnregistersEverything() async {
        let (service, backend) = make()
        _ = await service.register(.snapLeftHalf, chord: ctrlOptLeft)
        _ = await service.register(.snapRightHalf, chord: ctrlOptRight)
        await service.shutdown()
        #expect(backend.activeCount == 0)
        #expect(await service.registeredBindings().isEmpty)
    }

    @Test func chordDisplayStringUsesMacSymbolsInStandardOrder() {
        #expect(KeyChord(keyCode: KeyCode.tab, modifiers: [.option, .shift]).displayString == "⌥⇧⇥")
        #expect(ctrlOptLeft.displayString == "⌃⌥←")
    }
}

@Suite struct InputEventServiceTests {
    @Test func monitorRunsOnlyWhileSomeoneNeedsIt() async {
        let backend = FakeModifierBackend()
        let service = InputEventService(backend: backend)
        #expect(!backend.isRunning)
        await service.beginMonitoring()
        await service.beginMonitoring()
        #expect(backend.isRunning && backend.startCount == 1) // one owner, no duplicate monitors
        await service.endMonitoring()
        #expect(backend.isRunning)
        await service.endMonitoring()
        #expect(!backend.isRunning && backend.stopCount == 1)
    }

    @Test func modifierChangesAreDeliveredAndDeduplicated() async {
        let backend = FakeModifierBackend()
        let service = InputEventService(backend: backend)
        await service.beginMonitoring()
        let events = await service.modifiers()
        backend.change(to: [.option])
        backend.change(to: [.option]) // duplicate
        backend.change(to: [])
        #expect(await nextElement(from: events) == [.option])
        #expect(await nextElement(from: events) == [])
        #expect(await nextElement(from: events, timeout: .milliseconds(100)) == nil)
        await service.endMonitoring()
    }

    @Test func currentModifiersComeFromTheBackend() async {
        let backend = FakeModifierBackend()
        backend.setHeld([.option, .shift])
        let service = InputEventService(backend: backend)
        #expect(await service.currentModifiers() == [.option, .shift])
    }

    @Test func shutdownStopsMonitoringEvenIfUnbalanced() async {
        let backend = FakeModifierBackend()
        let service = InputEventService(backend: backend)
        await service.beginMonitoring()
        await service.beginMonitoring()
        await service.shutdown()
        #expect(!backend.isRunning)
    }
}

@Suite struct CarbonHotKeyBackendIntegrationTests {
    /// Real OS check: Carbon detects a duplicate registration and frees it after unregister. A key press
    /// cannot be simulated here, so delivery stays BLOCKED_MANUAL.
    @Test func osRejectsDuplicateChordUntilReleased() {
        let chord = KeyChord(keyCode: KeyCode.f19, modifiers: [.command, .option, .control, .shift])
        let first = CarbonHotKeyBackend()
        let second = CarbonHotKeyBackend()
        #expect(first.register(chord, token: 1))
        #expect(!second.register(chord, token: 1)) // already taken
        first.unregister(token: 1)
        #expect(second.register(chord, token: 1))
        second.unregister(token: 1)
    }

    @Test func deinitReleasesRegistrations() {
        let chord = KeyChord(keyCode: KeyCode.f18, modifiers: [.command, .option, .control, .shift])
        var first: CarbonHotKeyBackend? = CarbonHotKeyBackend()
        #expect(first?.register(chord, token: 7) == true)
        first = nil
        let second = CarbonHotKeyBackend()
        #expect(second.register(chord, token: 7))
        second.unregister(token: 7)
    }
}
