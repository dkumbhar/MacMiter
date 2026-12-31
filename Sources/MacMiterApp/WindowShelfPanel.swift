import AppKit
import MacMiterCore
import Observation
import SwiftUI
import UniformTypeIdentifiers

@MainActor
private struct SystemShelfApplicationOpener: ShelfApplicationOpening {
    func resolve(bundleID: String) async -> ShelfApplication? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID),
              url.isFileURL, url.pathExtension.lowercased() == "app",
              let actual = Bundle(url: url)?.bundleIdentifier,
              actual.lowercased() == bundleID.lowercased() else { return nil }
        return ShelfApplication(bundleID: actual, name: FileManager.default.displayName(atPath: url.path), url: url)
    }

    func open(_ app: ShelfApplication) async throws {
        guard !Task.isCancelled else { throw CancellationError() }
        guard let id = Bundle(url: app.url)?.bundleIdentifier, id.lowercased() == app.bundleID.lowercased()
        else { throw CocoaError(.fileReadNoSuchFile) }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        _ = try await NSWorkspace.shared.openApplication(at: app.url, configuration: configuration)
    }
}

enum ShelfSelection: Hashable {
    case pinned(String)
    case window(WindowID)
}

private struct WindowShelfView: View {
    let shelf: WindowShelfPanel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                FeatureLabel("Pinned Apps", .windowShelf, size: 24).font(.headline)
                Spacer()
                Button("Pin App…") { shelf.chooseApp() }
                    .disabled(shelf.working)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        if shelf.preferences.pinnedBundles.isEmpty {
                            Text("No pinned apps. Add an app above or use Pin next to an open window.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        ForEach(Array(shelf.preferences.pinnedBundles.enumerated()), id: \.element) { index, bundle in
                            let application = shelf.applications[bundle]
                            let name = application?.name ?? bundle
                            HStack {
                                Button(name) { shelf.launch(bundle) }
                                    .accessibilityLabel("Open \(name)")
                                    .disabled(application == nil || shelf.working)
                                if application == nil {
                                    Text(shelf.loadingPins ? "Checking…" : "Not Installed")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 4)
                                Button { shelf.move(bundle, by: -1) } label: { Image(systemName: "arrow.up") }
                                    .accessibilityLabel("Move \(name) up")
                                    .disabled(shelf.working || index == 0)
                                Button { shelf.move(bundle, by: 1) } label: { Image(systemName: "arrow.down") }
                                    .accessibilityLabel("Move \(name) down")
                                    .disabled(shelf.working || index == shelf.preferences.pinnedBundles.count - 1)
                                Button { shelf.unpin(bundle) } label: { Image(systemName: "pin.slash") }
                                    .accessibilityLabel("Unpin \(name)")
                                    .disabled(shelf.working)
                            }
                            .padding(4)
                            .background(shelf.selection == .pinned(bundle) ? Color.accentColor.opacity(0.18) : .clear,
                                        in: RoundedRectangle(cornerRadius: 5))
                            .accessibilityAddTraits(shelf.selection == .pinned(bundle) ? .isSelected : [])
                            .id(ShelfSelection.pinned(bundle))
                        }
                        Divider()
                        Text("Open Windows").font(.headline)
                        if !shelf.canShowWindows {
                            Text("Allow Accessibility in MacMiter Settings to see open windows. Pinned apps still work.")
                                .font(.caption).foregroundStyle(.secondary)
                        } else if shelf.windows.isEmpty {
                            Text("No switchable windows.").font(.caption).foregroundStyle(.secondary)
                        }
                        if shelf.canShowWindows && !shelf.groups.isEmpty {
                            Picker("Show windows from", selection: Binding(get: { shelf.appFilter }, set: { shelf.filter(by: $0) })) {
                                Text("All Apps").tag(nil as WindowShelfGroup.ID?)
                                ForEach(shelf.groups) { group in
                                    Text(shelf.appName(for: group.windows.first)).tag(Optional(group.id))
                                }
                            }
                            .disabled(shelf.working)
                            ForEach(shelf.filteredGroups) { group in
                                Text(shelf.appName(for: group.windows.first))
                                    .font(.subheadline.weight(.semibold))
                                    .accessibilityAddTraits(.isHeader)
                                    .padding(.top, 4)
                                ForEach(group.windows) { window in windowRow(window) }
                            }
                        }
                    }
                    .padding(.trailing, 4)
                }
                .onChange(of: shelf.selection) { _, selection in
                    if let selection { proxy.scrollTo(selection) }
                }
            }
            if let window = shelf.selectedWindow { selectionDetails(window) }
            if let message = shelf.message { Text(message).font(.caption).foregroundStyle(.secondary) }
            HStack {
                Text("↑ / ↓  Navigate   ↩  Open   ⌥↑ / ⌥↓  Reorder Pin")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Close") { shelf.dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(14)
    }

    private func windowRow(_ window: WindowDescriptor) -> some View {
        HStack {
            Button { shelf.selectWindow(window.id) } label: {
                HStack(spacing: 8) {
                    if let icon = NSRunningApplication(processIdentifier: window.pid)?.icon {
                        Image(nsImage: icon).resizable().scaledToFit().frame(width: 20, height: 20).accessibilityHidden(true)
                    }
                    Text(shelf.title(for: window)).lineLimit(1)
                    if window.isMinimized { Text("Minimized").font(.caption).foregroundStyle(.secondary) }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(shelf.working)
            .accessibilityHint("Select this window to see its actions")
            if let bundle = window.bundleID, shelf.preferences.pinnedID(matching: bundle) == nil {
                Button("Pin") { shelf.pin(bundle) }
                    .accessibilityLabel("Pin \(shelf.appName(for: window))")
                    .disabled(shelf.working)
            }
        }
        .padding(4)
        .background(shelf.selection == .window(window.id) ? Color.accentColor.opacity(0.18) : .clear,
                    in: RoundedRectangle(cornerRadius: 5))
        .accessibilityAddTraits(shelf.selection == .window(window.id) ? .isSelected : [])
        .id(ShelfSelection.window(window.id))
    }

    private func selectionDetails(_ window: WindowDescriptor) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Divider()
            Text(shelf.title(for: window)).font(.subheadline.weight(.semibold)).lineLimit(1)
            if let preview = shelf.previewImage {
                Image(decorative: preview, scale: 1).resizable().scaledToFit()
                    .frame(maxHeight: 145).frame(maxWidth: .infinity)
            }
            if let info = shelf.previewMessage {
                Text(info).font(.caption).foregroundStyle(.secondary)
            }
            if shelf.confirmClose == window.id {
                HStack {
                    Text("Close this window?").font(.caption)
                    Spacer()
                    Button("Cancel") { shelf.cancelClose() }
                    Button("Close Window", role: .destructive) { shelf.confirmWindowClose(window.id) }
                }
                .disabled(shelf.working)
            } else {
                HStack {
                    Button("Focus") { shelf.focus(window.id) }
                    Button(shelf.showPreview ? "Hide Preview" : "Show Preview") { shelf.togglePreview() }
                    Menu("Arrange") {
                        Button("Cycle Left") { shelf.perform(.snapLeft, on: window.id) }
                        Button("Cycle Right") { shelf.perform(.snapRight, on: window.id) }
                        Divider()
                        Button("Move to Next Display") { shelf.perform(.moveNext, on: window.id) }
                        Button("Move to Previous Display") { shelf.perform(.movePrevious, on: window.id) }
                    }
                    .disabled(!shelf.canPerform(.snapLeft, on: window))
                    Spacer(minLength: 0)
                    Button("Close Window…") { shelf.requestClose(window.id) }
                        .disabled(!shelf.canPerform(.close, on: window))
                }
                .disabled(shelf.working)
            }
        }
    }
}

/// User-invoked shelf with transient subscriptions. Pinned-app launching does not depend on TCC.
@MainActor @Observable
final class WindowShelfPanel: NSObject, NSWindowDelegate {
    private(set) var preferences = WindowShelfPreferences()
    private(set) var canEdit = false
    private(set) var message: String?
    private(set) var windows: [WindowDescriptor] = []
    private(set) var applications: [String: ShelfApplication] = [:]
    private(set) var canShowWindows = false
    private(set) var loadingPins = false
    private(set) var working = false
    private(set) var selection: ShelfSelection? {
        didSet {
            guard oldValue != selection else { return }
            confirmClose = nil
            refreshPreview()
        }
    }
    private(set) var appFilter: WindowShelfGroup.ID?
    private(set) var confirmClose: WindowID?
    private(set) var showPreview = false
    private(set) var previewImage: CGImage?
    private(set) var previewMessage: String?
    private var previewsEnabled = false
    private var snappingEnabled = false
    @ObservationIgnored private var previewTask: Task<Void, Never>?
    @ObservationIgnored private var rowKeyboardMode = true


    private let store: FileWindowShelfStore?
    private let registry: WindowRegistry
    private let permissions: PermissionService
    private let modules: ModuleManager
    private let actions: any WindowActionServiceProtocol
    private let capture: CaptureService
    private let opener = SystemShelfApplicationOpener()
    @ObservationIgnored private var panel: KeyboardPickerPanel?
    @ObservationIgnored private var chooser: NSOpenPanel?
    @ObservationIgnored private var session: UUID?
    @ObservationIgnored private var registryTask: Task<Void, Never>?
    @ObservationIgnored private var permissionTask: Task<Void, Never>?
    @ObservationIgnored private var lifecycleTask: Task<Void, Never>?
    @ObservationIgnored private var pinsTask: Task<Void, Never>?
    @ObservationIgnored private var actionTask: Task<Void, Never>?

    init(store: FileWindowShelfStore?, registry: WindowRegistry, permissions: PermissionService, modules: ModuleManager,
         actions: any WindowActionServiceProtocol, capture: CaptureService) {
        self.store = store
        self.registry = registry
        self.permissions = permissions
        self.modules = modules
        self.actions = actions
        self.capture = capture
        super.init()
        do {
            guard let store else { throw CocoaError(.fileReadNoPermission) }
            preferences = try store.load()
            canEdit = true
        } catch {
            message = "MacMiter couldn’t read the shelf settings. The existing file was not changed."
        }
    }

    func setEnabled(_ enabled: Bool) {
        var updated = preferences
        updated.enabled = enabled
        guard save(updated) else { return }
        if !enabled { dismiss() }
    }

    func show() {
        guard preferences.enabled else { return }
        if let panel { if chooser == nil { panel.presentInFront() }; return }
        let session = UUID()
        self.session = session
        message = nil
        let panel = KeyboardPickerPanel(pickerRect: NSRect(x: 0, y: 0, width: 520, height: 570))
        panel.title = "Window Shelf"
        panel.delegate = self
        panel.handleKey = { [weak self] in self?.handle($0) ?? false }
        normalizeSelection()
        rowKeyboardMode = true
        panel.contentView = NSHostingView(rootView: WindowShelfView(shelf: self))
        self.panel = panel
        let pointer = NSEvent.mouseLocation
        if let area = (NSScreen.screens.first { $0.frame.contains(pointer) } ?? NSScreen.main)?.visibleFrame {
            let width = min(area.width, panel.frame.width), height = min(area.height, panel.frame.height)
            panel.setFrame(NSRect(x: area.midX - width / 2, y: area.midY - height / 2, width: width, height: height), display: true)
        } else { panel.center() }
        panel.presentInFront()
        reloadPins()
        let permissions = self.permissions
        permissionTask = Task { [weak self] in
            let events = await permissions.events()
            await self?.updateAuthorization(session)
            for await event in events {
                guard !Task.isCancelled, let self, self.session == session else { break }
                switch event.kind {
                case .accessibility: await self.updateAuthorization(session)
                case .screenRecording: self.refreshPreview()
                }
            }
        }
        let modules = self.modules
        lifecycleTask = Task { [weak self] in
            let changes = await modules.updates()
            await self?.updateModules(session)
            for await _ in changes {
                guard !Task.isCancelled, self?.session == session else { break }
                await self?.updateModules(session)
            }
        }
    }

    func dismiss() {
        session = nil
        showPreview = false; appFilter = nil; previewsEnabled = false; snappingEnabled = false
        refreshPreview()
        for task in [registryTask, permissionTask, lifecycleTask, pinsTask, actionTask] { task?.cancel() }
        registryTask = nil; permissionTask = nil; lifecycleTask = nil; pinsTask = nil; actionTask = nil
        windows = []; applications = [:]; canShowWindows = false; loadingPins = false; working = false
        selection = nil
        let closing = panel
        panel = nil
        closing?.delegate = nil
        if let chooser { closing?.endSheet(chooser, returnCode: .cancel) }
        chooser = nil
        closing?.close()
    }

    func windowDidResignKey(_ notification: Notification) {
        if notification.object as? NSPanel === panel, chooser == nil { dismiss() }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        dismiss()
        return false
    }

    func chooseApp() {
        guard let panel, let session, chooser == nil, !working else { return }
        let chooser = NSOpenPanel()
        chooser.title = "Pin an App"
        chooser.allowedContentTypes = [.applicationBundle]
        chooser.allowsMultipleSelection = false
        chooser.directoryURL = URL(filePath: "/Applications", directoryHint: .isDirectory)
        self.chooser = chooser
        chooser.beginSheetModal(for: panel) { [weak self, weak chooser] result in
            guard let self, self.session == session else { return }
            self.chooser = nil
            guard result == .OK, let url = chooser?.url, url.isFileURL, url.pathExtension.lowercased() == "app",
                  let bundle = Bundle(url: url)?.bundleIdentifier else { return }
            self.pin(bundle)
        }
    }

    func pin(_ bundle: String) {
        guard session != nil, !working else { return }
        var updated = preferences
        guard updated.pin(bundle) else {
            message = "This app is already pinned, has an unsupported identifier, or the shelf is full."
            return
        }
        if save(updated) { reloadPins() }
    }

    func unpin(_ bundle: String) {
        guard !working else { return }
        var updated = preferences
        if updated.unpin(bundle), save(updated) { reloadPins() }
    }

    func move(_ bundle: String, by step: Int) {
        guard !working else { return }
        var updated = preferences
        if updated.move(bundle, by: step) { _ = save(updated) }
    }

    func launch(_ bundle: String) {
        guard let session, !working else { return }
        working = true
        let prefs = preferences
        let launch = ShelfLaunchService(opener: opener)
        actionTask = Task { [weak self] in
            let result = await launch.launch(bundle, in: prefs)
            guard let self, self.session == session, !Task.isCancelled else { return }
            self.working = false
            if result == .opened { self.dismiss() }
            else if result == .unavailable {
                self.message = "That app is not available. You can remove its pin."
                self.reloadPins()
            } else { self.message = "MacMiter couldn’t open that app." }
        }
    }

    var groups: [WindowShelfGroup] { WindowShelfRows.groups(windows) }

    var filteredGroups: [WindowShelfGroup] {
        guard let appFilter else { return groups }
        return groups.filter { $0.id == appFilter }
    }

    var selectedWindow: WindowDescriptor? {
        guard case .window(let id) = selection else { return nil }
        return windows.first { $0.id == id }
    }

    func appName(for window: WindowDescriptor?) -> String {
        guard let window else { return "Unknown App" }
        return NSRunningApplication(processIdentifier: window.pid)?.localizedName ?? window.bundleID ?? "Unknown App"
    }

    func title(for window: WindowDescriptor) -> String {
        window.title.flatMap { $0.isEmpty ? nil : $0 } ?? "Untitled Window"
    }

    func filter(by app: WindowShelfGroup.ID?) {
        appFilter = app
        normalizeSelection(preferWindow: true)
    }

    func selectWindow(_ id: WindowID) {
        guard !working, windows.contains(where: { $0.id == id }) else { return }
        selection = .window(id)
    }

    func canPerform(_ command: WindowShelfCommand, on window: WindowDescriptor) -> Bool {
        canShowWindows && command.isAvailable(for: window, snappingEnabled: snappingEnabled)
    }

    func requestClose(_ id: WindowID) {
        guard !working, let window = selectedWindow, window.id == id, canPerform(.close, on: window) else { return }
        confirmClose = id
    }
    func cancelClose() { confirmClose = nil }

    func confirmWindowClose(_ id: WindowID) {
        guard confirmClose == id, selectedWindow?.id == id else { return }
        confirmClose = nil
        perform(.close, on: id)
    }

    func focus(_ id: WindowID) { perform(.focus, on: id) }

    func perform(_ command: WindowShelfCommand, on id: WindowID) {
        guard let session, !working, let window = selectedWindow, window.id == id, canPerform(command, on: window) else { return }
        let requiresSnapping = !command.isAvailable(for: window, snappingEnabled: false)
        working = true
        message = nil
        let actions = self.actions
        let modules = self.modules
        actionTask = Task { [weak self] in
            let snapping = !requiresSnapping ? true : await modules.state(for: .snapping) == .running
            guard let self, self.session == session, !Task.isCancelled else { return }
            guard snapping else {
                self.working = false
                self.snappingEnabled = false
                self.message = "Enable Window Snapping to arrange windows from the shelf."
                return
            }
            let result = await actions.perform(command.action, on: id)
            guard self.session == session, !Task.isCancelled else { return }
            self.working = false
            switch result {
            case .success:
                if command == .focus { self.dismiss() }
                else { await self.updateWindows(session) }
            case .permissionDenied: await self.updateAuthorization(session)
            case .staleWindow: self.message = "That window is no longer open."
            case .displayUnavailable: self.message = "No destination display is available."
            default: self.message = "MacMiter couldn’t perform that window action."
            }
        }
    }

    func togglePreview() {
        showPreview.toggle()
        refreshPreview()
    }

    private func refreshPreview() {
        previewTask?.cancel()
        previewTask = nil
        previewImage = nil
        previewMessage = nil
        guard let session, showPreview, let window = selectedWindow, canShowWindows else { return }
        guard previewsEnabled else { previewMessage = "Enable Window Previews in Settings to see thumbnails."; return }
        guard !window.isMinimized else { previewMessage = "No preview for a minimized window."; return }
        previewMessage = "Loading preview…"
        let permissions = self.permissions
        let capture = self.capture
        previewTask = Task { [weak self] in
            // Avoid starting captures for every row as the user holds an arrow key.
            do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
            let result = await capture.preview(for: window)
            let screenRecording = await permissions.status(for: .screenRecording)
            guard let self, self.session == session, !Task.isCancelled, self.showPreview, self.canShowWindows,
                  self.selectedWindow?.id == window.id, self.selectedWindow?.isMinimized == false else { return }
            if WindowShelfPreviewPolicy.canDisplay(requested: window.id, selected: self.selectedWindow?.id,
                                                    previewsEnabled: self.previewsEnabled, screenRecording: screenRecording),
               case .thumbnail(let image) = result {
                self.previewImage = image.image
                self.previewMessage = nil
            } else {
                self.previewMessage = screenRecording == .granted ? "Preview unavailable for this window." :
                    "Screen Recording is optional. Allow it in Settings to see thumbnails."
            }
        }
    }

    private func updateModules(_ session: UUID) async {
        let suspended = await modules.isSuspended
        let previews = await modules.state(for: .previews) == .running
        let snapping = await modules.state(for: .snapping) == .running
        guard self.session == session, !Task.isCancelled else { return }
        if suspended { dismiss(); return }
        snappingEnabled = snapping
        if previewsEnabled != previews {
            previewsEnabled = previews
            refreshPreview()
        }
    }

    private var entries: [ShelfSelection] {
        preferences.pinnedBundles.map(ShelfSelection.pinned) + filteredGroups.flatMap { group in
            group.windows.map { .window($0.id) }
        }
    }

    private func normalizeSelection(preferWindow: Bool = false) {
        if let appFilter, !groups.contains(where: { $0.id == appFilter }) { self.appFilter = nil }
        let rows = entries
        if let selection, rows.contains(selection), !preferWindow || selectedWindow != nil { return }
        if preferWindow, let first = filteredGroups.first?.windows.first { selection = .window(first.id) }
        else { selection = rows.first }
    }

    private func handle(_ event: NSEvent) -> Bool {
        guard chooser == nil, !working else { return false }
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let code = UInt32(event.keyCode)
        if flags == .option, case .pinned(let bundle) = selection {
            if code == KeyCode.upArrow { move(bundle, by: -1); return true }
            if code == KeyCode.downArrow { move(bundle, by: 1); return true }
        }
        guard flags.isEmpty else { return false }
        switch code {
        case KeyCode.tab:
            rowKeyboardMode = false
            return false
        case KeyCode.upArrow, KeyCode.downArrow:
            rowKeyboardMode = true
            let rows = entries
            guard !rows.isEmpty else { return true }
            let step = code == KeyCode.upArrow ? -1 : 1
            let current = selection.flatMap { rows.firstIndex(of: $0) } ?? 0
            selection = rows[min(max(current + step, 0), rows.count - 1)]
        case KeyCode.returnKey:
            guard rowKeyboardMode else { return false }
            // Return activates the selected row. Standard Tab/Space also operate individual buttons.
            switch selection {
            case .pinned(let bundle): launch(bundle)
            case .window(let id): focus(id)
            case nil: break
            }
        case KeyCode.escape:
            if confirmClose != nil { cancelClose() } else { dismiss() }
        default: return false
        }
        return true
    }

    private func save(_ updated: WindowShelfPreferences) -> Bool {
        guard canEdit, let store else { return false }
        do {
            try store.save(updated)
            preferences = updated
            normalizeSelection()
            message = nil
            return true
        } catch {
            message = "MacMiter couldn’t save the shelf. Your previous choices are unchanged."
            return false
        }
    }

    private func reloadPins() {
        guard let session else { return }
        pinsTask?.cancel()
        loadingPins = true
        let ids = preferences.pinnedBundles
        let opener = self.opener
        pinsTask = Task { [weak self] in
            var resolved: [String: ShelfApplication] = [:]
            for id in ids {
                guard !Task.isCancelled else { return }
                resolved[id] = await opener.resolve(bundleID: id)
            }
            guard let self, self.session == session, !Task.isCancelled else { return }
            self.applications = resolved
            self.loadingPins = false
        }
    }

    private func updateAuthorization(_ session: UUID) async {
        let granted = await permissions.status(for: .accessibility) == .granted
        guard self.session == session, !Task.isCancelled else { return }
        canShowWindows = granted
        if !granted {
            registryTask?.cancel()
            registryTask = nil
            windows = []
            normalizeSelection()
            refreshPreview()
            return
        }
        guard registryTask == nil else { return }
        let registry = self.registry
        registryTask = Task { [weak self] in
            let events = registry.events()
            await registry.retain()
            if !Task.isCancelled {
                await self?.updateWindows(session)
                for await _ in events {
                    guard !Task.isCancelled else { break }
                    await self?.updateWindows(session)
                }
            }
            await registry.release()
        }
    }

    private func updateWindows(_ session: UUID) async {
        let snapshot = await registry.snapshot()
        guard self.session == session, canShowWindows, !Task.isCancelled else { return }
        let wasMinimized = selectedWindow?.isMinimized
        windows = WindowShelfRows.windows(snapshot, excludingPID: ProcessInfo.processInfo.processIdentifier, accessibility: .granted)
        normalizeSelection()
        if wasMinimized != selectedWindow?.isMinimized { refreshPreview() }
    }
}

struct WindowShelfSettings: View {
    let shelf: WindowShelfPanel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Enable Window Shelf", isOn: Binding(
                get: { shelf.preferences.enabled }, set: { shelf.setEnabled($0) }
            ))
            .disabled(!shelf.canEdit)
            Text("An optional panel for pinned apps and open windows. It does not replace or move the Dock.")
                .font(.caption).foregroundStyle(.secondary)
            if let message = shelf.message { Text(message).font(.caption).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.background, in: RoundedRectangle(cornerRadius: 10))
    }
}
