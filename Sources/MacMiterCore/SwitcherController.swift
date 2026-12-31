import Foundation

public enum SwitcherOutcome: Equatable, Sendable {
    /// The selected window was asked to take focus. Carries the typed result so callers can report failures.
    case committed(WindowID, WindowActionResult)
    /// The user cancelled. No action was taken and the original focus is untouched.
    case cancelled
    /// There was nothing to switch to: no windows, or every window closed during the session.
    case noWindows
}

/// Runs the Alt+Tab-style session: a "next"/"previous" chord opens it, the same chord cycles, releasing the
/// modifier commits, Esc cancels. It owns no global hook itself. Chords come from `ShortcutService`, modifier
/// state from `InputEventService`, and the focus change goes through `WindowActionService`.
///
/// Session-only bindings (Esc and the arrow keys) and the modifier monitor exist only while a session is open.
public actor SwitcherController {
    private struct Session {
        let token: UInt64
        var state: SwitcherState
        /// Modifiers of the opening chord, minus Shift. Releasing any of them commits.
        let commitModifiers: ModifierSet
        var bindings: [BindingID] = []
        var isMonitoring = false
    }

    private let shortcuts: ShortcutService
    private let input: InputEventService
    private let registry: WindowRegistry
    private let actions: any WindowActionServiceProtocol
    private let presenter: any SwitcherPresenting
    private let previews: CaptureService?
    private let broadcaster = EventBroadcaster<SwitcherOutcome>()

    private var started = false
    private var tasks: [Task<Void, Never>] = []
    private var session: Session?
    private var nextToken: UInt64 = 0
    private var previewTask: Task<Void, Never>?

    public init(
        shortcuts: ShortcutService, input: InputEventService, registry: WindowRegistry,
        actions: any WindowActionServiceProtocol, presenter: any SwitcherPresenting, previews: CaptureService? = nil
    ) {
        self.shortcuts = shortcuts
        self.input = input
        self.registry = registry
        self.actions = actions
        self.presenter = presenter
        self.previews = previews
    }

    public var isSessionActive: Bool { session != nil }

    public nonisolated func outcomes() -> AsyncStream<SwitcherOutcome> { broadcaster.stream() }

    // MARK: - Lifecycle

    public func start() async {
        guard !started else { return }
        started = true
        await registry.retain()
        // Subscribe to everything before returning so no early event is missed.
        let chords = await shortcuts.events()
        let modifierChanges = await input.modifiers()
        let windowEvents = registry.events()
        tasks = [
            Task { [weak self] in
                for await id in chords {
                    guard !Task.isCancelled, let self else { return }
                    await self.handle(id)
                }
            },
            Task { [weak self] in
                for await modifiers in modifierChanges {
                    guard !Task.isCancelled, let self else { return }
                    await self.modifiersChanged(modifiers)
                }
            },
            Task { [weak self] in
                for await event in windowEvents {
                    guard !Task.isCancelled, let self else { return }
                    if case .removed(let id) = event { await self.windowRemoved(id) }
                }
            },
        ]
    }

    /// Cancels any open session (no focus change) and releases every hook.
    public func stop() async {
        guard started else { return }
        started = false
        for task in tasks { task.cancel() }
        tasks = []
        await end()
        await registry.release()
    }

    // MARK: - Events

    private func handle(_ id: BindingID) async {
        switch id {
        case .switcherNext: await openOrAdvance(forward: true, trigger: id)
        case .switcherPrevious: await openOrAdvance(forward: false, trigger: id)
        case .switcherRight: await advance(forward: true)
        case .switcherLeft: await advance(forward: false)
        case .switcherCancel: await cancel()
        case .switcherClose: await closeSelected()
        default: break
        }
    }

    private func closeSelected() async {
        guard let selected = session?.state.selected else { return }
        let result = await actions.perform(.close, on: selected.id)
        if result == .success {
            await windowRemoved(selected.id)
        }
    }

    private func modifiersChanged(_ modifiers: ModifierSet) async {
        guard let session, !modifiers.isSuperset(of: session.commitModifiers) else { return }
        await commit()
    }

    private func windowRemoved(_ id: WindowID) async {
        guard session != nil else { return }
        session?.state.remove(id)
        guard let state = session?.state else { return }
        if state.isEmpty {
            await end()
            broadcaster.send(.noWindows)
        } else {
            await presenter.update(state)
            requestPreview()
        }
    }

    // MARK: - Session

    private func openOrAdvance(forward: Bool, trigger: BindingID) async {
        guard started else { return }
        if session != nil {
            await advance(forward: forward)
        } else {
            await begin(forward: forward, trigger: trigger)
        }
    }

    private func begin(forward: Bool, trigger: BindingID) async {
        let windows = await registry.snapshot()
        guard !windows.isEmpty else {
            broadcaster.send(.noWindows)
            return
        }
        let commitModifiers = (await shortcuts.chord(for: trigger)?.modifiers ?? []).subtracting(.shift)
        nextToken += 1
        let token = nextToken
        let state = SwitcherState(windows: windows, reverse: !forward)
        session = Session(token: token, state: state, commitModifiers: commitModifiers)

        await presenter.show(state)
        requestPreview()

        // The session may already have ended while the panel was being shown; then start no hooks.
        guard session?.token == token else { return }
        session?.isMonitoring = true
        await input.beginMonitoring()
        await registerSessionBinding(.switcherCancel, key: KeyCode.escape, modifiers: commitModifiers, token: token)
        await registerSessionBinding(.switcherLeft, key: KeyCode.leftArrow, modifiers: commitModifiers, token: token)
        await registerSessionBinding(.switcherRight, key: KeyCode.rightArrow, modifiers: commitModifiers, token: token)
        await registerSessionBinding(.switcherClose, key: KeyCode.w, modifiers: commitModifiers, token: token)

        // The user may have let go before monitoring began (a quick tap): that is a commit.
        if session?.token == token, !commitModifiers.isEmpty,
           !(await input.currentModifiers()).isSuperset(of: commitModifiers) {
            await commit()
        }
    }

    /// Esc and the arrows only exist while the switcher is open. A chord already owned elsewhere (for
    /// example snapping on the same arrows) is skipped: Tab navigation still works.
    private func registerSessionBinding(_ id: BindingID, key: UInt32, modifiers: ModifierSet, token: UInt64) async {
        let result = await shortcuts.register(id, chord: KeyChord(keyCode: key, modifiers: modifiers), allowBareKey: true)
        guard result == .registered else { return }
        if session?.token == token {
            session?.bindings.append(id)
        } else {
            await shortcuts.unregister(id) // the session ended while we were registering
        }
    }

    private func advance(forward: Bool) async {
        guard session != nil else { return }
        session?.state.advance(forward: forward)
        guard let state = session?.state else { return }
        await presenter.update(state)
        requestPreview()
    }

    private func commit() async {
        guard let selected = session?.state.selected else {
            await end()
            return
        }
        await end()
        let result = await actions.perform(.focus, on: selected.id)
        broadcaster.send(.committed(selected.id, result))
    }

    private func cancel() async {
        guard session != nil else { return }
        await end()
        broadcaster.send(.cancelled)
    }

    /// Releases every session resource exactly once. Safe to call when no session is open.
    private func end() async {
        guard let ended = session else { return }
        session = nil
        previewTask?.cancel()
        previewTask = nil
        for id in ended.bindings { await shortcuts.unregister(id) }
        if ended.isMonitoring { await input.endMonitoring() }
        await presenter.hide()
    }

    // MARK: - Previews

    private func requestPreview() {
        previewTask?.cancel()
        previewTask = nil
        guard let previews, let selected = session?.state.selected, let token = session?.token else { return }
        previewTask = Task { [weak self] in
            let preview = await previews.preview(for: selected)
            guard !Task.isCancelled, let self else { return }
            await self.deliver(preview, for: selected.id, token: token)
        }
    }

    private func deliver(_ preview: WindowPreview, for id: WindowID, token: UInt64) async {
        guard session?.token == token, session?.state.selected?.id == id else { return }
        await presenter.setPreview(preview, for: id)
    }
}
