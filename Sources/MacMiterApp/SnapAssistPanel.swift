import AppKit
import MacMiterCore
import Observation
import SwiftUI

@MainActor @Observable
private final class SnapAssistModel {
    let plan: SnapAssistPlan
    var windows: [WindowDescriptor] = []
    var selection: WindowID?
    var working = false
    var message: String?

    init(_ plan: SnapAssistPlan) { self.plan = plan }

    func update(_ windows: [WindowDescriptor]) {
        self.windows = windows
        if !windows.contains(where: { $0.id == selection }) { selection = windows.first?.id }
    }

    func move(_ direction: Int) {
        guard !windows.isEmpty else { return }
        let index = windows.firstIndex(where: { $0.id == selection }) ?? 0
        selection = windows[(index + direction + windows.count) % windows.count].id
    }
}

private struct SnapAssistChoices: View {
    let model: SnapAssistModel
    let choose: (WindowID) -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            FeatureLabel(model.plan.side == .left ? "Fill the Right Half" : "Fill the Left Half", .snapAssist, size: 24).font(.headline)
            Text("Choose a second window on this display. Cancel keeps the first window snapped.")
                .font(.caption).foregroundStyle(.secondary)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(model.windows) { row in
                            let app = NSRunningApplication(processIdentifier: row.pid)
                            let selected = model.selection == row.id
                            Button { choose(row.id) } label: {
                                HStack(spacing: 8) {
                                    if let icon = app?.icon {
                                        Image(nsImage: icon).resizable().scaledToFit().frame(width: 22, height: 22)
                                            .accessibilityHidden(true)
                                    }
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(row.title.flatMap { $0.isEmpty ? nil : $0 } ?? "Untitled Window").lineLimit(1)
                                        Text(app?.localizedName ?? row.bundleID ?? "Unknown App")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(7)
                                .background(selected ? Color.accentColor.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 5))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                            .disabled(model.working)
                            .id(row.id)
                        }
                    }
                }
                .onChange(of: model.selection) { _, id in if let id { proxy.scrollTo(id) } }
            }
            if let message = model.message { Text(message).font(.caption).foregroundStyle(.secondary) }
            HStack {
                Text("↑ / ↓  Navigate   ↩  Place   Esc  Cancel").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", action: cancel).disabled(model.working)
            }
        }
        .padding(14)
    }
}

@MainActor
final class SnapAssistPanel: NSObject, NSWindowDelegate {

    private let registry: WindowRegistry
    private let displays: DisplayRegistry
    private let permissions: PermissionService
    private let actions: any WindowActionServiceProtocol
    private let settingsStore: any SnapSettingsStore
    private let focusedWindow: @Sendable () async -> WindowToken?
    private var origin: NSRunningApplication?
    private var session: UUID?
    private var panel: KeyboardPickerPanel?
    private var model: SnapAssistModel?
    private var placementTask: Task<Void, Never>?
    private var windowTask: Task<Void, Never>?
    private var displayTask: Task<Void, Never>?
    private(set) var available = false
    private var rowKeyboardMode = true

    init(registry: WindowRegistry, displays: DisplayRegistry, permissions: PermissionService,
         actions: any WindowActionServiceProtocol, settingsStore: any SnapSettingsStore,
         focusedWindow: @escaping @Sendable () async -> WindowToken?) {
        self.registry = registry
        self.displays = displays
        self.permissions = permissions
        self.actions = actions
        self.settingsStore = settingsStore
        self.focusedWindow = focusedWindow
    }

    func setAvailable(_ available: Bool) {
        self.available = available
        if !available { dismiss() }
    }

    func start(_ side: SnapHalf) {
        guard available, session == nil else { return }
        let id = UUID()
        session = id
        let frontmost = NSWorkspace.shared.frontmostApplication
        origin = frontmost?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : frontmost
        placementTask = Task { [weak self] in
            guard let self else { return }
            let anchor = await self.focusedDescriptor()
            let display = await self.displays.snapshot().first { $0.id == anchor?.displayID }
            guard self.session == id, !Task.isCancelled else { return }
            if let origin = self.origin, origin.processIdentifier != NSWorkspace.shared.frontmostApplication?.processIdentifier {
                self.dismiss()
                return
            }
            guard let anchor, let display, let settings = try? self.settingsStore.load(),
                  let plan = SnapAssistPlan.make(anchor: anchor, side: side, display: display, settings: settings) else {
                self.rejectStart("Focus a supported, resizable window on a connected display and try again.")
                return
            }
            guard let latestFocus = await self.focusedWindow(),
                  let resolved = await self.registry.resolve(anchor.id), latestFocus == resolved.token,
                  self.session == id, !Task.isCancelled else {
                if self.session == id { self.dismiss() }
                return
            }
            let result = await self.actions.perform(plan.firstAction, on: anchor.id)
            let windows = await self.registry.snapshot()
            let liveDisplay = await self.displays.snapshot().first { $0.id == plan.display.id }
            guard self.session == id, !Task.isCancelled else { return }
            if let origin = self.origin, origin.processIdentifier != NSWorkspace.shared.frontmostApplication?.processIdentifier {
                // The user switched apps while the first placement was pending. Do not raise a panel or alert.
                self.dismiss()
                return
            }
            guard result == .success, liveDisplay == plan.display, plan.anchorIsPlaced(in: windows) else {
                self.rejectStart("MacMiter couldn’t verify the first half placement. No second window was moved.")
                return
            }
            let candidates = self.candidates(plan, windows: windows)
            guard !candidates.isEmpty else { self.dismiss(); return }
            let model = SnapAssistModel(plan)
            model.update(candidates)
            self.show(model, id: id)
        }
    }

    private func focusedDescriptor() async -> WindowDescriptor? {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        guard await permissions.status(for: .accessibility) == .granted,
              let token = await focusedWindow(), token.pid != ownPID else { return nil }
        for window in await registry.snapshot() where window.pid == token.pid {
            if let latest = await registry.resolve(window.id), latest.token == token { return latest.descriptor }
        }
        return nil
    }

    private func candidates(_ plan: SnapAssistPlan, windows: [WindowDescriptor]) -> [WindowDescriptor] {
        plan.candidates(in: windows).filter { $0.pid != ProcessInfo.processInfo.processIdentifier }
    }

    private func show(_ model: SnapAssistModel, id: UUID) {
        self.model = model
        rowKeyboardMode = true
        let panel = KeyboardPickerPanel(pickerRect: NSRect(x: 0, y: 0, width: 415, height: 350))
        panel.title = "Snap Assist"
        panel.delegate = self
        panel.handleKey = { [weak self] event in self?.handle(event) ?? false }
        panel.contentView = NSHostingView(rootView: SnapAssistChoices(model: model,
            choose: { [weak self] in self?.choose($0) }, cancel: { [weak self] in self?.dismiss(restoringOrigin: true) }))
        self.panel = panel
        if let primary = NSScreen.screens.first {
            let emptyHalf = ScreenCoordinates.flip(model.plan.secondFrame, primaryHeight: primary.frame.height)
            let width = min(emptyHalf.width, panel.frame.width), height = min(emptyHalf.height, panel.frame.height)
            panel.setFrame(NSRect(x: emptyHalf.midX - width / 2, y: emptyHalf.midY - height / 2, width: width, height: height), display: true)
        } else { panel.center() }
        panel.presentInFront()

        let windowEvents = registry.events()
        windowTask = Task { [weak self] in
            await self?.refresh(id: id)
            for await _ in windowEvents {
                guard !Task.isCancelled else { break }
                await self?.refresh(id: id)
            }
        }
        let displayEvents = displays.events()
        displayTask = Task { [weak self] in
            for await _ in displayEvents {
                guard !Task.isCancelled, let self, self.session == id else { break }
                let current = await self.displays.snapshot().first { $0.id == model.plan.display.id }
                if self.session == id, current != model.plan.display { self.dismiss(restoringOrigin: true); break }
            }
        }
    }

    private func refresh(id: UUID) async {
        let windows = await registry.snapshot()
        guard session == id, let model, !model.working, !Task.isCancelled else { return }
        guard model.plan.anchorIsPlaced(in: windows) else { dismiss(restoringOrigin: true); return }
        let choices = candidates(model.plan, windows: windows)
        guard !choices.isEmpty else { dismiss(restoringOrigin: true); return }
        model.update(choices)
    }

    private func handle(_ event: NSEvent) -> Bool {
        guard let model, !model.working, event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
        else { return false }
        switch UInt32(event.keyCode) {
        case KeyCode.tab:
            rowKeyboardMode = false
            return false
        case KeyCode.upArrow, KeyCode.downArrow:
            rowKeyboardMode = true
            model.move(UInt32(event.keyCode) == KeyCode.upArrow ? -1 : 1)
        case KeyCode.returnKey:
            guard rowKeyboardMode else { return false }
            if let id = model.selection { choose(id) }
        case KeyCode.escape: dismiss(restoringOrigin: true)
        default: return false
        }
        return true
    }

    private func choose(_ target: WindowID) {
        guard let id = session, let model, !model.working, model.windows.contains(where: { $0.id == target }) else { return }
        model.working = true
        model.message = nil
        let plan = model.plan
        placementTask = Task { [weak self] in
            guard let self else { return }
            let before = await self.registry.snapshot()
            // Refresh just the two affected processes; never substitute another window for a stale selection.
            let pids = Set(before.filter { $0.id == target || $0.id == plan.anchorID }.map(\.pid))
            for pid in pids {
                guard self.session == id, !Task.isCancelled else { return }
                await self.registry.refresh(pid: pid)
            }
            let windows = await self.registry.snapshot()
            let current = await self.displays.snapshot().first { $0.id == plan.display.id }
            guard self.session == id, !Task.isCancelled else { return }
            guard let settings = try? self.settingsStore.load(),
                  let action = plan.followUp(for: target, in: windows, display: current, settings: settings) else {
                model.working = false
                model.message = "The window, display, or snap settings changed. No second window was moved."
                model.update(self.candidates(plan, windows: windows))
                return
            }
            let result = await self.actions.perform(action, on: target)
            let actual = await self.registry.resolve(target)?.descriptor.frame
            guard self.session == id, !Task.isCancelled else { return }
            model.working = false
            if result == .success, let actual, SnapAssistPlan.matches(actual: actual, expected: plan.secondFrame) {
                self.dismiss(restoringOrigin: true)
            } else {
                model.message = "MacMiter couldn’t verify the second placement. The selected window may have moved or resized."
            }
        }
    }

    func dismiss(restoringOrigin: Bool = false) {
        let restore = restoringOrigin && panel?.isKeyWindow == true && NSApp.isActive ? origin : nil
        origin = nil
        session = nil
        for task in [placementTask, windowTask, displayTask] { task?.cancel() }
        placementTask = nil; windowTask = nil; displayTask = nil
        let closing = panel
        panel = nil
        model = nil
        closing?.delegate = nil
        closing?.close()
        if let restore, !restore.isTerminated { restore.activate(options: []) }
    }

    func windowDidResignKey(_ notification: Notification) {
        if notification.object as? NSPanel === panel { dismiss() }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        dismiss(restoringOrigin: true)
        return false
    }

    private func rejectStart(_ message: String) {
        dismiss()
        let alert = NSAlert()
        alert.messageText = "Snap Assist Couldn’t Start"
        alert.informativeText = message
        ForegroundDialogs.showNotice(alert)
    }
}
