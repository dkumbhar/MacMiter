import AppKit
import MacMiterCore
import Observation
import SwiftUI

@MainActor @Observable
private final class FindWindowModel {
    var query = ""
    var search = WindowSearchState()
    var scope: WindowScope = .all
    var context = WindowScopeContext(frontmostPID: nil, focusedDisplay: nil)
    var preferences = SwitcherPreferences()
    var windows: [WindowDescriptor] = []
    var candidates: [WindowID: WindowSearchCandidate] = [:]

    func applyScope() {
        let filtered = scope.filter(windows, context: context, preferences: preferences)
        search.replaceCandidates(filtered.compactMap { candidates[$0.id] })
    }
    var icons: [WindowID: NSImage] = [:]
    var status: String?
    var isLoading = true
    var isCommitting = false
}

private struct FindWindowResults: View {
    let model: FindWindowModel
    let choose: (WindowID) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            FeatureLabel("Search Scope", .scopedSwitching, size: 19).font(.caption.weight(.semibold))
            Picker("Search scope", selection: Binding(get: { model.scope }, set: { newScope in
                model.scope = newScope
                model.status = nil
                model.applyScope()
            })) {
                Text("All Windows").tag(WindowScope.all)
                Text("Current App").tag(WindowScope.currentApp)
                Text("Focused Display").tag(WindowScope.focusedDisplay)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityLabel("Search scope")
            .disabled(model.isLoading || model.isCommitting)
            if let status = model.status {
                Text(status).font(.callout).foregroundStyle(.secondary)
            }
            if model.isLoading {
                ProgressView("Loading windows…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.search.results.isEmpty {
                ContentUnavailableView(
                    emptyTitle, systemImage: "macwindow", description: emptyDescription
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(model.search.results) { row in
                                let selected = row.id == model.search.selectedID
                                Button { choose(row.id) } label: {
                                    HStack(spacing: 10) {
                                        Group {
                                            if let icon = model.icons[row.id] {
                                                Image(nsImage: icon).resizable().scaledToFit()
                                            } else {
                                                Image(systemName: "macwindow")
                                            }
                                        }
                                        .frame(width: 22, height: 22)
                                        .accessibilityHidden(true)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(row.title ?? "Untitled Window").lineLimit(1)
                                            Text(row.isMinimized ? "\(row.appName) · Minimized" : row.appName)
                                                .font(.caption).foregroundStyle(.secondary)
                                        }
                                        Spacer(minLength: 0)
                                    }
                                    .padding(8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(selected ? Color.accentColor.opacity(0.20) : .clear, in: RoundedRectangle(cornerRadius: 6))
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(selected ? .isSelected : [])
                                .disabled(model.isCommitting)
                                .id(row.id)
                            }
                        }
                    }
                    .onChange(of: model.search.selectedID) { _, id in
                        if let id { proxy.scrollTo(id) }
                    }
                }
            }
            Divider()
            Text("↑ / ↓  Navigate     ↩  Focus window     Esc  Cancel")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var emptyTitle: String {
        if !model.scope.hasAnchor(model.context) { return "Scope Unavailable" }
        if model.scope != .all { return "No Windows in This Scope" }
        return model.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "No Switchable Windows" : "No Matching Windows"
    }

    private var emptyDescription: Text? {
        guard model.scope != .all else { return nil }
        return Text("Choose All Windows to search outside this scope.")
    }
}

/// A key panel for typing, separate from the non-activating cycle switcher. No event monitor or hotkey.
@MainActor
final class FindWindowPanel: NSObject, NSWindowDelegate, NSSearchFieldDelegate {
    let preferences: FindWindowPreferences
    private let registry: WindowRegistry
    private let focusedWindow: @Sendable () async -> WindowToken?
    private let permissions: PermissionService
    private let actions: any WindowActionServiceProtocol
    private var model = FindWindowModel()
    private var panel: ForegroundPickerPanel?
    private var field: NSSearchField?
    private var previousApp: NSRunningApplication?
    private var eventsTask: Task<Void, Never>?
    private var focusTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var session: UUID?
    private(set) var isAvailable = false

    init(registry: WindowRegistry, permissions: PermissionService, actions: any WindowActionServiceProtocol,
         preferences: FindWindowPreferences, focusedWindow: @escaping @Sendable () async -> WindowToken?) {
        self.preferences = preferences
        self.focusedWindow = focusedWindow
        self.registry = registry
        self.permissions = permissions
        self.actions = actions
    }

    func setAvailable(_ available: Bool) {
        isAvailable = available
        if !available { dismiss() }
    }

    func show() {
        guard isAvailable else { return }
        if let panel {
            panel.presentInFront(initialResponder: field)
            return
        }
        guard session == nil else { return }
        let id = UUID()
        let front = NSWorkspace.shared.frontmostApplication
        previousApp = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : front
        session = id
        model = FindWindowModel()
        model.preferences = preferences.value

        let updates = registry.events()
        eventsTask = Task { [weak self] in
            guard let self else { return }
            let originPID = self.previousApp?.processIdentifier
            let context = await self.captureContext(frontmostPID: originPID)
            guard self.session == id, !Task.isCancelled else { return }
            if let originPID, NSWorkspace.shared.frontmostApplication?.processIdentifier != originPID {
                self.dismiss()
                return
            }
            self.model.context = context
            let newPanel = self.makePanel()
            self.panel = newPanel
            self.place(newPanel)
            newPanel.presentInFront(initialResponder: self.field)
            await self.refresh(session: id)
            for await _ in updates {
                guard !Task.isCancelled, self.session == id else { break }
                self.scheduleRefresh(session: id)
            }
        }
    }

    private func captureContext(frontmostPID: pid_t?) async -> WindowScopeContext {
        guard let frontmostPID, let token = await focusedWindow(), token.pid == frontmostPID else {
            return WindowScopeContext(frontmostPID: frontmostPID, focusedDisplay: nil)
        }
        // Require the actual AX-focused token to be in the registry. Never use pointer display or guessed MRU.
        for window in await registry.snapshot() where window.pid == frontmostPID {
            if let current = await registry.resolve(window.id), current.token == token {
                return WindowScopeContext(frontmostPID: frontmostPID, focusedDisplay: current.descriptor.displayID)
            }
        }
        return WindowScopeContext(frontmostPID: frontmostPID, focusedDisplay: nil)
    }

    func dismiss(restorePrevious: Bool = false) {
        let restore = restorePrevious && panel?.isKeyWindow == true && NSApp.isActive ? previousApp : nil
        previousApp = nil
        session = nil
        eventsTask?.cancel()
        eventsTask = nil
        focusTask?.cancel()
        focusTask = nil
        refreshTask?.cancel()
        refreshTask = nil
        let closingPanel = panel
        panel = nil
        field = nil
        closingPanel?.delegate = nil
        closingPanel?.close()
        model = FindWindowModel()
        if let restore, !restore.isTerminated { restore.activate(options: []) }
    }

    func windowDidResignKey(_ notification: Notification) {
        guard notification.object as? NSPanel === panel else { return }
        // The user deliberately moved focus; do not bring a different app forward.
        dismiss()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        dismiss(restorePrevious: true)
        return false
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let field, notification.object as? NSSearchField === field else { return }
        updateQuery(field.stringValue)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        // Let the text system handle active input-method composition.
        guard control === field, !textView.hasMarkedText() else { return false }
        switch command {
        case #selector(NSResponder.moveUp(_:)): moveSelection(forward: false)
        case #selector(NSResponder.moveDown(_:)): moveSelection(forward: true)
        case #selector(NSResponder.insertNewline(_:)):
            if let selection = model.search.selectedID { choose(selection) }
        case #selector(NSResponder.cancelOperation(_:)): dismiss(restorePrevious: true)
        default: return false
        }
        return true
    }

    @objc private func submitSearch(_ sender: NSSearchField) {
        // NSSearchField's clear button also sends its action. Never focus a window from this path.
        updateQuery(sender.stringValue)
    }

    private func updateQuery(_ query: String) {
        guard model.query != query else { return }
        model.query = query
        model.status = nil
        model.search.updateQuery(query)
        announceSelection()
    }

    private func moveSelection(forward: Bool) {
        guard !model.isCommitting else { return }
        model.search.moveSelection(forward: forward)
        announceSelection()
    }

    private func scheduleRefresh(session id: UUID) {
        guard refreshTask == nil else { return }
        refreshTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
            guard let self, self.session == id, !Task.isCancelled else { return }
            // Clear before awaiting the snapshot so updates during the refresh schedule another pass.
            self.refreshTask = nil
            await self.refresh(session: id)
        }
    }

    private func refresh(session id: UUID) async {
        let allowed = await permissions.status(for: .accessibility) == .granted
        guard session == id, !Task.isCancelled else { return }
        guard allowed else { dismiss(); return }
        let windows = await registry.snapshot()
        guard session == id, !Task.isCancelled else { return }
        let myPID = ProcessInfo.processInfo.processIdentifier
        var apps: [pid_t: NSRunningApplication] = [:]
        var icons: [WindowID: NSImage] = [:]
        let candidates = windows.compactMap { descriptor -> WindowSearchCandidate? in
            guard descriptor.pid != myPID, descriptor.capabilities.contains(.focus) else { return nil }
            let app = apps[descriptor.pid] ?? NSRunningApplication(processIdentifier: descriptor.pid)
            apps[descriptor.pid] = app
            icons[descriptor.id] = app?.icon
            let title = descriptor.title.flatMap { $0.isEmpty ? nil : $0 }
            return WindowSearchCandidate(id: descriptor.id, appName: app?.localizedName ?? descriptor.bundleID ?? "Unknown App",
                                         title: title, isMinimized: descriptor.isMinimized)
        }
        model.icons = icons
        model.windows = windows
        model.candidates = Dictionary(uniqueKeysWithValues: candidates.map { ($0.id, $0) })
        model.applyScope()
        model.isLoading = false
    }

    private func choose(_ target: WindowID) {
        guard let id = session, isAvailable, !model.isCommitting,
              model.search.results.contains(where: { $0.id == target }) else { return }
        model.isCommitting = true
        model.status = nil
        focusTask = Task { [weak self] in
            guard let self, self.session == id, !Task.isCancelled else { return }
            let result = await self.actions.perform(.focus, on: target)
            guard self.session == id, !Task.isCancelled else { return }
            self.model.isCommitting = false
            switch result {
            case .success, .permissionDenied: self.dismiss()
            case .staleWindow:
                await self.refresh(session: id)
                if self.session == id { self.model.status = "That window is no longer available." }
            default: self.model.status = "MacMiter couldn’t focus that window. Choose another window or press Esc."
            }
        }
    }

    private func makePanel() -> ForegroundPickerPanel {
        let panel = ForegroundPickerPanel(pickerRect: NSRect(x: 0, y: 0, width: 510, height: 430))
        panel.title = "Find Window"
        panel.delegate = self
        let field = NSSearchField()
        field.placeholderString = "Search by app or window title"
        field.setAccessibilityLabel("Find window by app or title")
        field.delegate = self
        field.target = self
        field.action = #selector(submitSearch(_:))
        self.field = field
        let results = NSHostingView(rootView: FindWindowResults(model: model, choose: { [weak self] in self?.choose($0) }))
        results.sizingOptions = []
        let content = NSView()
        for child in [field as NSView, results] {
            child.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(child)
        }
        NSLayoutConstraint.activate([
            field.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
            field.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
            field.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
            results.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 10),
            results.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            results.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            results.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        panel.contentView = content
        panel.initialFirstResponder = field
        return panel
    }

    private func place(_ panel: NSPanel) {
        let pointer = NSEvent.mouseLocation
        guard let area = (NSScreen.screens.first { $0.frame.contains(pointer) } ?? NSScreen.main)?.visibleFrame else {
            panel.center()
            return
        }
        let width = min(panel.frame.width, area.width)
        let height = min(panel.frame.height, area.height)
        panel.setFrame(NSRect(x: area.midX - width / 2, y: area.midY - height / 2, width: width, height: height), display: true)
    }

    private func announceSelection() {
        guard let panel, let selected = model.search.results.first(where: { $0.id == model.search.selectedID }) else { return }
        let label = [selected.title, selected.appName].compactMap { $0 }.joined(separator: ", ")
        NSAccessibility.post(element: panel, notification: .announcementRequested, userInfo: [
            .announcement: label, .priority: NSAccessibilityPriorityLevel.medium.rawValue,
        ])
    }
}

/// Binds Find Window to the existing switcher module's enable, sleep, permission and shutdown transitions.
@MainActor
final class SwitcherWithFindWindow: AppModule {
    nonisolated let id: FeatureID = .windowSwitcher
    private let switching: SwitcherModule
    private let find: FindWindowPanel

    init(switching: SwitcherModule, find: FindWindowPanel) {
        self.switching = switching
        self.find = find
    }

    func start() async throws {
        try await switching.start()
        find.setAvailable(true)
    }

    func stop() async {
        find.setAvailable(false)
        await switching.stop()
    }
}
