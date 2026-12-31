import AppKit
import MacMiterCore
import Observation
import SwiftUI

@MainActor @Observable
private final class KeyboardZonesModel {
    var layoutID: UUID
    var plan: KeyboardZonePlan
    var selected = 0
    var working = false
    var message: String?
    let layouts: [CustomSnapLayout]

    init(plan: KeyboardZonePlan, layouts: [CustomSnapLayout]) {
        self.plan = plan
        self.layoutID = plan.layout.id
        self.layouts = layouts
    }
}

@MainActor
private struct KeyboardZonePicker: View {
    let model: KeyboardZonesModel
    let selectLayout: @MainActor @Sendable (UUID) -> Void
    let place: @MainActor @Sendable (Int) -> Void
    let cancel: @MainActor @Sendable () -> Void

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 10) {
            Picker("Keyboard layout", selection: $model.layoutID) {
                ForEach(model.layouts) { Text($0.name).tag($0.id) }
            }
            .onChange(of: model.layoutID) { _, requested in
                guard requested != model.plan.layout.id else { return }
                selectLayout(requested)
                // A layout that changed since opening the picker must not replace the current plan.
                if model.layoutID != model.plan.layout.id { model.layoutID = model.plan.layout.id }
            }
            .disabled(model.working)
            GeometryReader { proxy in
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 6).fill(.quaternary)
                    ForEach(Array(model.plan.choices.enumerated()), id: \.element.id) { index, choice in
                        let zone = choice.zone.normalizedRect
                        RoundedRectangle(cornerRadius: 4)
                            .fill(index == model.selected ? Color.accentColor.opacity(0.40) : Color.secondary.opacity(0.20))
                            .overlay { if let number = choice.number { Text(String(number)).font(.caption.bold()) } }
                            .frame(width: zone.width * proxy.size.width, height: zone.height * proxy.size.height)
                            .offset(x: zone.minX * proxy.size.width, y: zone.minY * proxy.size.height)
                    }
                }
            }
            .frame(height: 90)
            .accessibilityHidden(true)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(model.plan.choices.enumerated()), id: \.element.id) { index, choice in
                            Button { place(index) } label: {
                                HStack {
                                    if let number = choice.number { Text(String(number)).monospacedDigit() }
                                    Text(choice.zone.name).lineLimit(1)
                                    Spacer()
                                }
                                .padding(6)
                                .background(index == model.selected ? Color.accentColor.opacity(0.18) : .clear,
                                            in: RoundedRectangle(cornerRadius: 5))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(index == model.selected ? .isSelected : [])
                            .disabled(model.working)
                            .id(index)
                        }
                    }
                }
                .onChange(of: model.selected) { _, index in proxy.scrollTo(index) }
            }
            if let message = model.message { Text(message).font(.caption).foregroundStyle(.secondary) }
            HStack {
                Text("1–9  Place   ↑ / ↓  Navigate   ↩  Apply").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", action: cancel).disabled(model.working)
            }
        }
        .padding(14)
    }
}

/// A one-shot key panel; number events are handled only by this panel while it is key.
@MainActor
final class KeyboardZonesPanel: NSObject, NSWindowDelegate {

    private static let preferenceKey = ApplicationIdentity.keyboardLayoutKey
    private let registry: WindowRegistry
    private let displays: DisplayRegistry
    private let permissions: PermissionService
    private let actions: any WindowActionServiceProtocol
    private let layoutStore: any CustomSnapLayoutStore
    private let settingsStore: any SnapSettingsStore
    private let focusedWindow: @Sendable () async -> WindowToken?
    private var panel: KeyboardPickerPanel?
    private var model: KeyboardZonesModel?
    private var session: UUID?
    private var work: Task<Void, Never>?
    private var origin: NSRunningApplication?
    private(set) var available = false

    init(registry: WindowRegistry, displays: DisplayRegistry, permissions: PermissionService,
         actions: any WindowActionServiceProtocol, layoutStore: any CustomSnapLayoutStore,
         settingsStore: any SnapSettingsStore, focusedWindow: @escaping @Sendable () async -> WindowToken?) {
        self.registry = registry
        self.displays = displays
        self.permissions = permissions
        self.actions = actions
        self.layoutStore = layoutStore
        self.settingsStore = settingsStore
        self.focusedWindow = focusedWindow
    }

    func setAvailable(_ available: Bool) {
        self.available = available
        if !available { dismiss() }
    }

    func show() {
        guard available, session == nil else { return }
        let id = UUID()
        session = id
        origin = NSWorkspace.shared.frontmostApplication
        work = Task { [weak self] in
            guard let self else { return }
            let target = await self.focusedDescriptor()
            let screens = await self.displays.snapshot()
            guard self.session == id, !Task.isCancelled else { return }
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == self.origin?.processIdentifier else {
                self.dismiss(); return
            }
            guard let target, let display = screens.first(where: { $0.id == target.displayID }) else {
                self.explainNoTarget()
                self.dismiss()
                return
            }
            let settings = (try? self.settingsStore.load()) ?? .defaults
            let options = self.layouts()
            let plans = options.compactMap { KeyboardZonePlan.make(window: target, display: display, layout: $0, settings: settings) }
            let preferred = UserDefaults.standard.string(forKey: Self.preferenceKey).flatMap(UUID.init(uuidString:))
            let savedPlan = plans.first(where: { $0.layout.id == preferred })
            let fallback = plans.first(where: { $0.layout.id == CustomSnapLayout.twoColumnsEqual.id }) ?? plans.first
            guard let plan = savedPlan ?? fallback else {
                self.explainNoTarget()
                self.dismiss()
                return
            }
            let model = KeyboardZonesModel(plan: plan, layouts: plans.map(\.layout))
            if preferred != nil && savedPlan == nil { model.message = "The saved keyboard layout is unavailable. Showing a preset instead." }
            self.present(model, on: display)
        }
    }

    private func focusedDescriptor() async -> WindowDescriptor? {
        guard await permissions.status(for: .accessibility) == .granted,
              let token = await focusedWindow(), token.pid != ProcessInfo.processInfo.processIdentifier else { return nil }
        for window in await registry.snapshot() where window.pid == token.pid {
            if let resolved = await registry.resolve(window.id), resolved.token == token { return resolved.descriptor }
        }
        return nil
    }

    private func layouts() -> [CustomSnapLayout] {
        var used: Set<UUID> = []
        let stored = (try? layoutStore.load())?.layouts ?? []
        return (Array(stored.prefix(48)) + CustomSnapLayout.defaultPresets).filter { used.insert($0.id).inserted }
    }

    private func present(_ model: KeyboardZonesModel, on display: DisplayDescriptor) {
        self.model = model
        let panel = KeyboardPickerPanel(pickerRect: NSRect(x: 0, y: 0, width: 420, height: 340))
        panel.title = "Place in Zone"
        panel.delegate = self
        panel.handleKey = { [weak self] in self?.handle($0) ?? false }
        panel.contentView = NSHostingView(rootView: KeyboardZonePicker(model: model,
            selectLayout: { [weak self] in self?.selectLayout($0) },
            place: { [weak self] in self?.place($0) }, cancel: { [weak self] in self?.dismiss(restoringOrigin: true) }))
        self.panel = panel
        if let screen = NSScreen.screens.first(where: {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == display.id
        }) {
            let area = screen.visibleFrame
            let width = min(area.width, panel.frame.width), height = min(area.height, panel.frame.height)
            panel.setFrame(.init(x: area.midX - width / 2, y: area.midY - height / 2, width: width, height: height), display: true)
        } else { panel.center() }
        panel.presentInFront()
    }

    private func selectLayout(_ id: UUID) {
        guard let model, !model.working, let chosen = model.layouts.first(where: { $0.id == id }),
              let settings = try? settingsStore.load(),
              let plan = KeyboardZonePlan.make(window: model.plan.window, display: model.plan.display, layout: chosen, settings: settings)
        else { return }
        model.plan = plan
        model.selected = 0
        model.message = nil
        UserDefaults.standard.set(id.uuidString, forKey: Self.preferenceKey)
    }

    private func handle(_ event: NSEvent) -> Bool {
        guard let model, event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty else { return false }
        guard !model.working else { return true }
        switch UInt32(event.keyCode) {
        case KeyCode.escape: dismiss(restoringOrigin: true)
        case KeyCode.returnKey: place(model.selected)
        case KeyCode.upArrow: model.selected = max(0, model.selected - 1)
        case KeyCode.downArrow: model.selected = min(model.plan.choices.count - 1, model.selected + 1)
        default:
            guard let digit = event.characters?.first?.wholeNumberValue else { return false }
            if let index = model.plan.choices.firstIndex(where: { $0.number == digit }) { place(index) }
        }
        return true
    }

    private func place(_ index: Int) {
        guard let id = session, let model, !model.working, model.plan.choices.indices.contains(index) else { return }
        model.working = true
        let plan = model.plan
        let target = plan.choices[index].frame
        work = Task { [weak self] in
            guard let self else { return }
            let screens = await self.displays.snapshot()
            let actual = await self.registry.resolve(plan.window.id)?.descriptor
            let currentLayout = self.layouts().first(where: { $0.id == plan.layout.id })
            guard self.session == id, !Task.isCancelled else { return }
            guard let settings = try? self.settingsStore.load(),
                  plan.matches(window: actual, display: screens.first(where: { $0.id == plan.display.id }), layout: currentLayout, settings: settings),
                  DisplayTopology.bestDisplay(for: target, in: screens)?.id == plan.display.id else {
                model.message = "The window, layout, or display changed. Close and reopen the picker."
                model.working = false
                return
            }
            let result = await self.actions.perform(.setFrame(target), on: plan.window.id)
            let placed = await self.registry.resolve(plan.window.id)?.descriptor.frame
            guard self.session == id, !Task.isCancelled else { return }
            model.working = false
            let fits = placed.map {
                abs($0.minX - target.minX) <= 2 && abs($0.minY - target.minY) <= 2 &&
                abs($0.width - target.width) <= 2 && abs($0.height - target.height) <= 2
            } ?? false
            if result == .success, fits { self.dismiss(restoringOrigin: true) }
            else { model.message = "MacMiter couldn’t verify the requested placement. The window may have moved or been resized." }
        }
    }

    func dismiss(restoringOrigin: Bool = false) {
        let restore = restoringOrigin && panel?.isKeyWindow == true && NSApp.isActive ? origin : nil
        origin = nil
        session = nil
        work?.cancel()
        work = nil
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

    private func explainNoTarget() {
        let alert = NSAlert()
        alert.messageText = "No Eligible Focused Window"
        alert.informativeText = "Focus a resizable window on a connected display, then try Place in Zone again."
        ForegroundDialogs.showNotice(alert)
    }
}

@MainActor
final class SnappingWithPanels: AppModule {
    nonisolated let id: FeatureID = .snapping
    private let snapping: SnappingModule
    private let zones: KeyboardZonesPanel
    private let assist: SnapAssistPanel
    private let tiling: TilingPanel

    init(snapping: SnappingModule, zones: KeyboardZonesPanel, assist: SnapAssistPanel, tiling: TilingPanel) {
        self.snapping = snapping
        self.zones = zones
        self.assist = assist
        self.tiling = tiling
    }

    func start() async throws {
        try await snapping.start()
        zones.setAvailable(true)
        assist.setAvailable(true)
        tiling.setAvailable(true)
    }

    func stop() async {
        zones.setAvailable(false)
        assist.setAvailable(false)
        tiling.setAvailable(false)
        await snapping.stop()
    }
}
