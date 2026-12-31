import AppKit
import ColorSync
import MacMiterCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model: ModulesViewModel
    let profiles: ProfileViewModel
    private let displays: DisplayRegistry
    private let profile: ProfileService
    private let shortcuts: ShortcutService
    private let input: InputEventService
    private let sleepWake: SleepWakeCoordinator
    private let dockLock: DockLockService
    private let switcherPresenter: SwitcherPanelPresenter
    private let findWindow: FindWindowPanel
    private let clipboard: ClipboardHistoryService
    let clipboardPresenter: ClipboardPanelPresenter
    let workspaceLayouts: WorkspaceLayoutService
    let layoutsViewModel: WorkspaceLayoutsViewModel
    let snapSettingsViewModel: SnapSettingsViewModel
    let menuBarDeclutter: MenuBarDeclutterService
    let menuBarViewModel: MenuBarDeclutterViewModel
    private let snapping: SnappingModule
    private let keyboardZones: KeyboardZonesPanel
    private let snapAssist: SnapAssistPanel
    private let tiling: TilingPanel
    let windowShelf: WindowShelfPanel
    private let settingsBackup: SettingsBackupModel
    private let launchAtLogin = LaunchAtLoginModel(manager: SystemLoginItemManager())
    private var clipboardShortcutTask: Task<Void, Never>?
    private var isTerminating = false

    override init() {
        let settingsStore = (try? FileSettingsStore.standard())
            ?? FileSettingsStore(fileURL: AppStoragePaths.temporaryFile("settings.json"))
        let profileStore = (try? FileProfileStore.standard())
            ?? FileProfileStore(fileURL: AppStoragePaths.temporaryFile("profile.json"))
        let snapSettingsStore = (try? FileSnapSettingsStore.standard())
            ?? FileSnapSettingsStore(fileURL: AppStoragePaths.temporaryFile("snap-settings.json"))
        let customLayoutStore = (try? FileCustomSnapLayoutStore.standard())
            ?? FileCustomSnapLayoutStore(fileURL: AppStoragePaths.temporaryFile("snap-layouts.json"))
        let menuBarSettingsStore = (try? FileMenuBarDeclutterSettingsStore.standard())
            ?? FileMenuBarDeclutterSettingsStore(fileURL: AppStoragePaths.temporaryFile("menubar-declutter.json"))
        let settingsBackup = SettingsBackupModel(service: SettingsBackupCoordinator(
            profile: profileStore.fileURL, snap: snapSettingsStore.fileURL, templates: customLayoutStore.fileURL,
            journal: profileStore.fileURL.deletingLastPathComponent().appending(path: "settings-import-recovery.json")
        ))
        // On macOS 27.3 and later macOS no longer lists MacMiter when it asks for Accessibility, so a request
        // also opens the pane where the user adds it with +. Only ever in response to "Request Access".
        let permissions = PermissionService(checker: SystemPermissionChecker(), openSettings: { kind in
            Task { @MainActor in NSWorkspace.shared.open(kind.settingsURL) }
        })

        // Window layer (T03-T05).
        let displays = DisplayRegistry(provider: SystemDisplayProvider())
        let windowSource = SystemWindowSource()
        let registry = WindowRegistry(source: windowSource, permissions: permissions, displays: displays)
        let actions = WindowActionService(
            registry: registry,
            displays: displays,
            permissions: permissions,
            mutator: windowSource,
            settingsStore: snapSettingsStore
        )

        // Input layer (T06) and the profile that decides which chords are registered (T09).
        let shortcuts = ShortcutService(backend: CarbonHotKeyBackend())
        let input = InputEventService(backend: SystemModifierMonitor())
        let profile = ProfileService(shortcuts: shortcuts, store: profileStore)

        // Feature modules (T07-T09).
        let capture = CaptureService(backend: ScreenCaptureKitBackend(), permissions: permissions)
        let switcherPresenter = SwitcherPanelPresenter()
        let switcher = SwitcherController(
            shortcuts: shortcuts, input: input, registry: registry, actions: actions,
            presenter: switcherPresenter, previews: capture
        )
        let findWindow = FindWindowPanel(
            registry: registry, permissions: permissions, actions: actions,
            preferences: FindWindowPreferences(store: try? FileSwitcherPreferencesStore.standard()),
            focusedWindow: { await windowSource.focusedWindow() }
        )
        // Extended Features
        let clipboardStore = (try? FileClipboardStore.standard())
            ?? FileClipboardStore(fileURL: AppStoragePaths.temporaryFile("clipboard-history.json"))
        let clipboardSettingsStore = (try? FileClipboardSettingsStore.standard())
            ?? FileClipboardSettingsStore(fileURL: AppStoragePaths.temporaryFile("clipboard-settings.json"))
        let clipboard = ClipboardHistoryService(
            pasteboard: SystemPasteboard(),
            store: clipboardStore,
            settingsStore: clipboardSettingsStore,
            profile: profile
        )
        let clipboardPresenter = ClipboardPanelPresenter(service: clipboard)
        let finder = FinderService()
        let layoutStore = (try? FileWorkspaceLayoutStore.standard())
            ?? FileWorkspaceLayoutStore(fileURL: AppStoragePaths.temporaryFile("layouts.json"))
        let batchPlacement = VerifiedWindowPlacement(registry: registry, displays: displays, permissions: permissions, actions: actions)
        let workspaceLayouts = WorkspaceLayoutService(
            registry: registry, actions: actions, store: layoutStore, displays: displays, batch: batchPlacement,
            displayIdentity: { id in
                guard let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue(),
                      let value = CFUUIDCreateString(nil, uuid) else { return nil }
                return value as String
            }
        )

        // Edge Drag Snapping & Custom Layouts
        let snapPreviewPresenter = SnapPreviewPresenter()
        let dragObserver = SystemDragObserver()
        let edgeDragSnapping = EdgeDragSnappingService(
            displays: displays,
            registry: registry,
            actions: actions,
            observer: dragObserver,
            presenter: snapPreviewPresenter,
            settingsStore: snapSettingsStore,
            layoutStore: customLayoutStore
        )

        // Experimental Dock lock (T10): off by default, observation only, with a kill switch.
        let dockLock = DockLockService(displays: displays, observer: SystemPointerObserver())
        let snapping = SnappingModule(
            shortcuts: shortcuts,
            registry: registry,
            actions: actions,
            profile: profile,
            edgeSnapping: edgeDragSnapping
        )
        let keyboardZones = KeyboardZonesPanel(
            registry: registry, displays: displays, permissions: permissions, actions: actions,
            layoutStore: customLayoutStore, settingsStore: snapSettingsStore,
            focusedWindow: { await windowSource.focusedWindow() }
        )
        let snapAssist = SnapAssistPanel(registry: registry, displays: displays, permissions: permissions,
                                         actions: actions, settingsStore: snapSettingsStore,
                                         focusedWindow: { await windowSource.focusedWindow() })
        let tiling = TilingPanel(registry: registry, displays: displays, executor: batchPlacement, settingsStore: snapSettingsStore,
                                 focusedWindow: { await windowSource.focusedWindow() })
        let menuBarPresenter = MenuBarDeclutterPresenter()
        let menuBarDeclutter = MenuBarDeclutterService(presenter: menuBarPresenter, store: menuBarSettingsStore, profile: profile)
        let menuBarViewModel = MenuBarDeclutterViewModel(service: menuBarDeclutter)

        let modules: [any AppModule] = [
            SwitcherWithFindWindow(switching: SwitcherModule(controller: switcher, profile: profile), find: findWindow),
            SnappingWithPanels(snapping: snapping, zones: keyboardZones, assist: snapAssist, tiling: tiling),
            capture,
            clipboard,
            finder,
            workspaceLayouts,
            menuBarDeclutter,
            dockLock,
        ]
        let manager = ModuleManager(modules: modules, store: settingsStore, permissions: permissions)
        let windowShelf = WindowShelfPanel(store: try? FileWindowShelfStore.standard(), registry: registry,
                                           permissions: permissions, modules: manager, actions: actions, capture: capture)
        switcherPresenter.onWillShow = { [weak findWindow, weak keyboardZones, weak windowShelf, weak snapAssist,
                                          weak tiling, weak clipboardPresenter] in
            clipboardPresenter?.hide()
            findWindow?.dismiss()
            keyboardZones?.dismiss()
            windowShelf?.dismiss()
            snapAssist?.dismiss()
            tiling?.dismiss()
        }
        // A kill switch or watchdog trip also switches the feature off for good (until the user turns it on).
        Task { await dockLock.setTripHandler { _ in Task { try? await manager.setEnabled(.dockLock, false) } } }

        self.displays = displays
        self.profile = profile
        self.shortcuts = shortcuts
        self.input = input
        self.dockLock = dockLock
        self.switcherPresenter = switcherPresenter
        self.findWindow = findWindow
        self.clipboard = clipboard
        self.clipboardPresenter = clipboardPresenter
        self.workspaceLayouts = workspaceLayouts
        self.layoutsViewModel = WorkspaceLayoutsViewModel(service: workspaceLayouts)
        self.snapSettingsViewModel = SnapSettingsViewModel(settingsStore: snapSettingsStore, layoutStore: customLayoutStore)
        self.snapping = snapping
        self.keyboardZones = keyboardZones
        self.snapAssist = snapAssist
        self.tiling = tiling
        self.windowShelf = windowShelf
        self.settingsBackup = settingsBackup
        self.menuBarDeclutter = menuBarDeclutter
        self.menuBarViewModel = menuBarViewModel
        sleepWake = SleepWakeCoordinator(power: SystemPowerProvider(), modules: manager, displays: displays)
        profiles = ProfileViewModel(service: profile)
        model = ModulesViewModel(
            manager: manager, permissions: permissions, capabilities: CapabilityRegistry(modules: manager)
        )
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Menu bar utility: no Dock icon.
        NSApp.setActivationPolicy(.accessory)
        Task {
            let ticket = settingsBackup.beginStartup()
            if settingsBackup.startupBlocked { openSettings(tab: .general); return }
            await displays.start()
            await profile.load() // the chosen profile must be known before any module registers chords
            await self.updateSwitcherHints()
            await profiles.start()
            await model.start()
            if let ticket {
                let rejected = await profile.statuses().contains { row in
                    guard ticket.checkBindings.contains(row.binding.id), case .failed = row.state else { return false }
                    return true
                }
                if rejected || !settingsBackup.completeStartup(ticket) {
                    await model.shutdown()
                    await profiles.shutdown()
                    guard settingsBackup.rollBackStartup(ticket, shortcutConflict: rejected) else {
                        openSettings(tab: .general)
                        return
                    }
                    await profile.load()
                    await updateSwitcherHints()
                    await profiles.start()
                    await model.start()
                    openSettings(tab: .general)
                }
            }
            // Launch quietly. Permission setup is an explicit menu action; recovery errors still open Settings.
            await layoutsViewModel.refresh()
            await snapSettingsViewModel.refresh()
            await menuBarViewModel.load()
            await sleepWake.start() // after the modules are up, so a sleep never races their start

            self.clipboardShortcutTask = Task { [weak self = self] in
                guard let self else { return }
                for await binding in await self.shortcuts.events() {
                    if binding == .clipboardToggle, self.isClipboardEnabled {
                        self.toggleClipboardHistory()
                    } else if binding == .menuBarToggle, self.isMenuBarDeclutterEnabled {
                        await self.menuBarDeclutter.toggle()
                    }
                }
            }

            for await _ in await profile.updates() {
                await self.updateSwitcherHints()
            }
        }
    }

    /// Shows the switcher chord actually in use, including one the user recorded, in the switcher footer.
    private func updateSwitcherHints() async {
        let bindings = await profile.effectiveBindings()
        let snappingOn = model.rows.first(where: { $0.id == .snapping })?.isEnabled ?? true
        guard let next = bindings.first(where: { $0.id == .switcherNext })?.chord else {
            switcherPresenter.setHints(.forProfile(await profile.activeProfile, snappingActive: snappingOn))
            return
        }
        let snapChords = snappingOn ? Set(bindings.filter { $0.feature == .snapping }.map(\.chord)) : []
        switcherPresenter.setHints(.forSwitcher(next: next, snapChords: snapChords))
    }

    var needsWindowPermission: Bool {
        model.permissionRows.contains { $0.id == .accessibility && $0.status != .granted }
    }

    var isFindWindowAvailable: Bool {
        model.rows.first(where: { $0.id == .windowSwitcher })?.state == .running
    }

    func openFindWindow() {
        guard findWindow.isAvailable, !switcherPresenter.isVisible else { return }
        keyboardZones.dismiss()
        snapAssist.dismiss()
        windowShelf.dismiss()
        tiling.dismiss()
        clipboardPresenter.hide()
        findWindow.show()
    }

    var isKeyboardZonesAvailable: Bool {
        model.rows.first(where: { $0.id == .snapping })?.state == .running
    }

    func openKeyboardZones() {
        guard keyboardZones.available, !switcherPresenter.isVisible else { return }
        findWindow.dismiss()
        snapAssist.dismiss()
        windowShelf.dismiss()
        tiling.dismiss()
        clipboardPresenter.hide()
        keyboardZones.show()
    }

    func openWindowShelf() {
        guard windowShelf.preferences.enabled, !switcherPresenter.isVisible else { return }
        findWindow.dismiss()
        keyboardZones.dismiss()
        snapAssist.dismiss()
        tiling.dismiss()
        clipboardPresenter.hide()
        windowShelf.show()
    }

    func openSnapAssist(_ side: SnapHalf) {
        guard snapAssist.available, !switcherPresenter.isVisible else { return }
        findWindow.dismiss()
        keyboardZones.dismiss()
        windowShelf.dismiss()
        tiling.dismiss()
        clipboardPresenter.hide()
        snapAssist.start(side)
    }

    var canUndoTiling: Bool { tiling.canUndo }

    func openTiling(undo: Bool = false) {
        guard !switcherPresenter.isVisible else { return }
        findWindow.dismiss(); keyboardZones.dismiss(); snapAssist.dismiss(); windowShelf.dismiss(); clipboardPresenter.hide()
        if undo { tiling.undo() } else { tiling.open() }
    }

    func toggleClipboardHistory() {
        guard isClipboardEnabled, !switcherPresenter.isVisible else { return }
        findWindow.dismiss(); keyboardZones.dismiss(); snapAssist.dismiss(); windowShelf.dismiss(); tiling.dismiss()
        clipboardPresenter.toggle()
    }

    /// Opens only Settings (or its attached sheet) after closing any transient picker.
    func openSettings(tab: SettingsView.Tab? = nil) {
        findWindow.dismiss(); keyboardZones.dismiss(); snapAssist.dismiss(); windowShelf.dismiss(); tiling.dismiss()
        clipboardPresenter.hide()
        SettingsWindowController.show(
            model: model,
            profiles: profiles,
            clipboard: clipboard,
            layouts: layoutsViewModel,
            snapSettings: snapSettingsViewModel,
            menuBar: menuBarViewModel,
            findWindowPreferences: findWindow.preferences,
            windowShelf: windowShelf,
            settingsBackup: settingsBackup,
            launchAtLogin: launchAtLogin,
            tab: tab
        )
    }

    /// Quick Snap menu: acts on the frontmost window through `SnappingModule` (a no-op while snapping is off).
    func quickSnap(_ action: WindowAction) {
        Task { await snapping.performOnFrontmost(action) }
    }

    var isSnappingEnabled: Bool {
        model.rows.first(where: { $0.id == .snapping })?.isEnabled ?? false
    }

    var isClipboardEnabled: Bool {
        model.rows.first(where: { $0.id == .clipboardHistory })?.isEnabled ?? false
    }

    var isWorkspaceLayoutsEnabled: Bool {
        model.rows.first(where: { $0.id == .workspaceLayouts })?.isEnabled ?? false
    }

    var isMenuBarDeclutterEnabled: Bool {
        model.rows.first(where: { $0.id == .menuBarDeclutter })?.isEnabled ?? false
    }

    /// Emergency stop for the Dock lock experiment (menu bar). Rolls back and switches the feature off.
    func dockLockKillSwitch() {
        Task { await dockLock.killSwitch() }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        launchAtLogin.refresh()
        // Picks up a permission granted in System Settings as soon as the user returns.
        Task { await model.permissionsMayHaveChanged() }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Defer termination until cleanup has finished; reply exactly once.
        guard !isTerminating else { return .terminateLater }
        isTerminating = true
        windowShelf.dismiss()
        clipboardShortcutTask?.cancel()
        clipboardShortcutTask = nil
        Task {
            await sleepWake.stop()
            await model.shutdown()
            await profiles.shutdown()
            await shortcuts.shutdown()
            await input.shutdown()
            await displays.stop()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

/// Quick Snap menu entries, grouped as they appear in the menu bar.
struct QuickSnapItem: Identifiable {
    struct Group: Identifiable {
        let id: String
        let items: [QuickSnapItem]
    }

    let title: String
    let action: WindowAction
    var id: String { title }

    static let groups: [Group] = [
        Group(id: "halves", items: [
            QuickSnapItem(title: "Left Half", action: .snap(.leftHalf)),
            QuickSnapItem(title: "Right Half", action: .snap(.rightHalf)),
            QuickSnapItem(title: "Top Half", action: .snap(.topHalf)),
            QuickSnapItem(title: "Bottom Half", action: .snap(.bottomHalf)),
        ]),
        Group(id: "quadrants", items: [
            QuickSnapItem(title: "Top Left", action: .snap(.topLeft)),
            QuickSnapItem(title: "Top Right", action: .snap(.topRight)),
            QuickSnapItem(title: "Bottom Left", action: .snap(.bottomLeft)),
            QuickSnapItem(title: "Bottom Right", action: .snap(.bottomRight)),
        ]),
        Group(id: "thirds", items: [
            QuickSnapItem(title: "Left Third", action: .snap(.leftThird)),
            QuickSnapItem(title: "Center Third", action: .snap(.centerThird)),
            QuickSnapItem(title: "Right Third", action: .snap(.rightThird)),
            QuickSnapItem(title: "Left Two Thirds", action: .snap(.leftTwoThirds)),
            QuickSnapItem(title: "Right Two Thirds", action: .snap(.rightTwoThirds)),
        ]),
        Group(id: "size", items: [
            QuickSnapItem(title: "Center (80%)", action: .snap(.center)),
            QuickSnapItem(title: "Almost Maximize", action: .snap(.almostMaximize)),
            QuickSnapItem(title: "Maximize", action: .snap(.maximize)),
            QuickSnapItem(title: "Restore Previous Size", action: .restore),
        ]),
        Group(id: "displays", items: [
            QuickSnapItem(title: "Move to Next Display (⌃⌥⌘→)", action: .moveToNextDisplay),
            QuickSnapItem(title: "Move to Previous Display (⌃⌥⌘←)", action: .moveToPreviousDisplay),
        ]),
    ]
}

@main
struct MacMiterApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra("MacMiter", systemImage: "macwindow.on.rectangle") {
            Text("MacMiter")
                .font(.headline)

            Menu("Profile: \(delegate.profiles.active.displayName)") {
                ForEach(ProfileID.allCases, id: \.self) { profile in
                    Button {
                        Task { await delegate.profiles.select(profile) }
                    } label: {
                        if delegate.profiles.active == profile {
                            Label(profile.displayName, systemImage: "checkmark")
                        } else {
                            Text(profile.displayName)
                        }
                    }
                }
            }

            if delegate.needsWindowPermission {
                Button("Set Up Window Permissions…") { delegate.openSettings(tab: .permissions) }
            }
            Button { delegate.openFindWindow() } label: { FeatureLabel("Find Window…", .findWindow, size: 18) }
                .disabled(!delegate.isFindWindowAvailable)
            if delegate.windowShelf.preferences.enabled {
                Button { delegate.openWindowShelf() } label: { FeatureLabel("Window Shelf…", .windowShelf, size: 18) }
            }

            Menu("Quick Snap") {
                Button { delegate.openKeyboardZones() } label: { FeatureLabel("Place in Zone…", .keyboardZones, size: 18) }
                    .disabled(!delegate.isKeyboardZonesAvailable)
                Button { delegate.openSnapAssist(.left) } label: { FeatureLabel("Left Half + Assist…", .snapAssist, size: 18) }
                    .disabled(!delegate.isKeyboardZonesAvailable)
                Button { delegate.openSnapAssist(.right) } label: { FeatureLabel("Right Half + Assist…", .snapAssist, size: 18) }
                    .disabled(!delegate.isKeyboardZonesAvailable)
                Button { delegate.openTiling() } label: { FeatureLabel("Tile Open Windows…", .oneShotTiling, size: 18) }
                    .disabled(!delegate.isKeyboardZonesAvailable)
                Button("Undo Last Tiling…") { delegate.openTiling(undo: true) }
                    .disabled(!delegate.canUndoTiling)
                Divider()
                ForEach(QuickSnapItem.groups) { group in
                    ForEach(group.items) { item in
                        Button(item.title) { delegate.quickSnap(item.action) }
                    }
                    if group.id != QuickSnapItem.groups.last?.id { Divider() }
                }
            }
            .disabled(!delegate.isSnappingEnabled)

            Menu("Layouts") {
                if delegate.layoutsViewModel.layouts.isEmpty {
                    Text("No Saved Layouts")
                } else {
                    ForEach(delegate.layoutsViewModel.layouts) { layout in
                        Button("Preview \(layout.name)…") {
                            delegate.openSettings(tab: .general)
                            delegate.layoutsViewModel.prepareRestore(layout)
                        }
                    }
                    Divider()
                }
                Button("Save Current Layout…") {
                    delegate.openSettings()
                }
            }
            .disabled(!delegate.isWorkspaceLayoutsEnabled)

            Divider()

            Button { delegate.toggleClipboardHistory() } label: { FeatureLabel("Clipboard History", .clipboardPrivacy, size: 18) }
            .disabled(!delegate.isClipboardEnabled)

            Divider()

            Button("Settings…") {
                delegate.openSettings()
            }
            .keyboardShortcut(",")
            Button("Emergency Stop: Dock Lock") { delegate.dockLockKillSwitch() }
            Divider()
            Button("Quit MacMiter") { NSApplication.shared.terminate(nil) }
                .keyboardShortcut("q")
        }
    }
}

@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    private static var shared: SettingsWindowController?
    private static let tabState = SettingsTabState()

    static func show(
        model: ModulesViewModel,
        profiles: ProfileViewModel,
        clipboard: ClipboardHistoryService,
        layouts: WorkspaceLayoutsViewModel,
        snapSettings: SnapSettingsViewModel,
        menuBar: MenuBarDeclutterViewModel,
        findWindowPreferences: FindWindowPreferences,
        windowShelf: WindowShelfPanel,
        settingsBackup: SettingsBackupModel,
        launchAtLogin: LaunchAtLoginModel,
        tab: SettingsView.Tab? = nil
    ) {
        if let tab {
            tabState.selected = tab
        }

        if shared == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 680, height: 580),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            window.title = "MacMiter Settings"
            window.center()
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(
                rootView: SettingsView(
                    model: model,
                    profiles: profiles,
                    clipboard: clipboard,
                    layouts: layouts,
                    snapSettings: snapSettings,
                    menuBar: menuBar,
                    findWindowPreferences: findWindowPreferences,
                    windowShelf: windowShelf,
                    settingsBackup: settingsBackup,
                    launchAtLogin: launchAtLogin,
                    tabState: tabState
                )
            )

            let controller = SettingsWindowController(window: window)
            window.delegate = controller
            shared = controller
        }

        guard let controller = shared, let window = controller.window else { return }

        // Elevate activation policy temporarily so macOS brings the settings window to the foreground
        NSApp.setActivationPolicy(.regular)
        ForegroundDialogs.presentSettings(window)
    }

    func windowWillClose(_ notification: Notification) {
        // Revert to accessory mode when settings window is closed
        NSApp.setActivationPolicy(.accessory)
    }
}
