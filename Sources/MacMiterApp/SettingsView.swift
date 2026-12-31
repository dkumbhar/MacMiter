import AppKit
import MacMiterCore
import SwiftUI

@MainActor
@Observable
final class SettingsTabState {
    var selected: SettingsView.Tab

    init(selected: SettingsView.Tab = .general) {
        self.selected = selected
    }
}

struct SettingsView: View {
    let model: ModulesViewModel
    let profiles: ProfileViewModel
    let clipboard: ClipboardHistoryService
    let layouts: WorkspaceLayoutsViewModel
    let snapSettings: SnapSettingsViewModel
    @ObservedObject var menuBar: MenuBarDeclutterViewModel
    let findWindowPreferences: FindWindowPreferences
    let windowShelf: WindowShelfPanel
    let settingsBackup: SettingsBackupModel
    let launchAtLogin: LaunchAtLoginModel
    @Bindable var tabState: SettingsTabState

    enum Tab: String, CaseIterable, Identifiable {
        case general = "General"
        case shortcuts = "Shortcuts"
        case permissions = "Permissions"
        case experimental = "Experimental"

        var id: String { rawValue }

        var systemImage: String {
            switch self {
            case .general: "square.grid.2x2"
            case .shortcuts: "keyboard"
            case .permissions: "hand.raised"
            case .experimental: "flask"
            }
        }
    }

    @State private var recordingBindingID: BindingID?
    @State private var localEventMonitor: Any?
    @State private var persistClipboardToDisk = false
    @State private var clipboardRetention = ClipboardRetention.never
    @State private var clipboardPrivacy: ClipboardPrivacyStatus?
    @State private var clipboardPrivacyError: String?
    @State private var confirmingClipboardClear = false
    @State private var newLayoutName = ""
    @State private var saveWorkspaceTitles = false
    @State private var renamingLayoutID: UUID?
    @State private var renameDraft = ""

    // Custom Snap Layout Designer state
    @State private var newCustomSnapLayoutName = ""
    @State private var selectedTemplateIndex = 0

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $tabState.selected) {
                generalTab
                    .tabItem { Label(Tab.general.rawValue, systemImage: Tab.general.systemImage) }
                    .tag(Tab.general)

                shortcutsTab
                    .tabItem { Label(Tab.shortcuts.rawValue, systemImage: Tab.shortcuts.systemImage) }
                    .tag(Tab.shortcuts)

                permissionsTab
                    .tabItem { Label(Tab.permissions.rawValue, systemImage: Tab.permissions.systemImage) }
                    .tag(Tab.permissions)

                experimentalTab
                    .tabItem { Label(Tab.experimental.rawValue, systemImage: Tab.experimental.systemImage) }
                    .tag(Tab.experimental)
            }
            .padding(20)

            if let message = model.errorMessage ?? profiles.errorMessage {
                errorBanner(message: message)
            }
        }
        .frame(minWidth: 620, minHeight: 520)
        .onAppear {
            Task {
                await model.permissionsMayHaveChanged()
                persistClipboardToDisk = await clipboard.isPersistToDiskEnabled()
                clipboardRetention = await clipboard.retention()
                clipboardPrivacy = await clipboard.privacyStatus()
                await layouts.refresh()
                await snapSettings.refresh()
                await menuBar.load()
            }
        }
        .sheet(isPresented: Binding(get: { layouts.restorePreview != nil }, set: { if !$0 { layouts.cancelRestore() } })) {
            WorkspaceRestoreSheet(model: layouts)
        }
        .onDisappear {
            stopRecording()
            model.stopWatchingForPermissionChanges()
            Task { await snapSettings.flushPendingSave() }
        }
    }

    private func errorBanner(message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(Color(nsColor: .windowBackgroundColor))
        .accessibilityLabel("Error: \(message)")
    }

    // MARK: - General Tab (Modules)

    private var generalTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                headerView(
                    title: "MacMiter Features",
                    subtitle: "Find, snap, and restore your windows."
                )

                VStack(spacing: 12) {
                    StartupSettings(model: launchAtLogin)
                    SettingsBackupCard(model: settingsBackup)
                    WindowShelfSettings(shelf: windowShelf)
                    ForEach(model.rows.filter { !$0.id.isExperimental }) { row in
                        VStack(spacing: 8) {
                            ModuleCardView(row: row, onToggle: { newValue in
                                Task {
                                    await model.setEnabled(row.id, newValue)
                                    if row.id == .workspaceLayouts {
                                        await layouts.refresh()
                                    }
                                    if row.id == .snapping {
                                        await snapSettings.refresh()
                                    }
                                }
                            })

                            if row.id == .windowSwitcher && row.isEnabled {
                                FindWindowSettings(preferences: findWindowPreferences)
                            }

                            if row.id == .snapping && row.isEnabled {
                                snapMarginsAndCenteringCard
                                customSnapLayoutsCard
                            }

                            if row.id == .clipboardHistory && row.isEnabled {
                                clipboardControlsCard
                            }

                            if row.id == .workspaceLayouts && row.isEnabled {
                                workspaceLayoutsCard
                            }

                            if row.id == .menuBarDeclutter && row.isEnabled {
                                menuBarDeclutterCard
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Snapping Margins & Centering Card

    private var snapMarginsAndCenteringCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Window Margins, Centering & Edge Snapping")
                .font(.headline)
                .foregroundStyle(.primary)

            Toggle(isOn: Binding(
                get: { snapSettings.settings.edgeSnappingEnabled },
                set: { val in Task { await snapSettings.setEdgeSnappingEnabled(val) } }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Custom Edge Drag Snapping (Experimental)")
                        .font(.subheadline.weight(.medium))
                    Text("Off by default so macOS handles drag-to-edge tiling. When enabled, MacMiter can preview and apply its own edge layouts.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityLabel("Custom edge drag snapping, experimental")

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Center Window Size: \(Int(snapSettings.settings.centerProportion * 100))% of screen")
                        .font(.subheadline)
                    Spacer()
                }
                Slider(
                    value: Binding(
                        get: { Double(snapSettings.settings.centerProportion) },
                        set: { val in snapSettings.adjust { $0.centerProportion = val } }
                    ),
                    in: 0.5...0.95,
                    step: 0.05
                )
                .accessibilityLabel("Center window dimension ratio")
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Almost-Maximize Margin: \(Int(snapSettings.settings.almostMaximizeMargin)) pt")
                        .font(.subheadline)
                    Spacer()
                }
                Slider(
                    value: Binding(
                        get: { Double(snapSettings.settings.almostMaximizeMargin) },
                        set: { val in snapSettings.adjust { $0.almostMaximizeMargin = val } }
                    ),
                    in: 0...80,
                    step: 5
                )
                .accessibilityLabel("Almost-maximize outer margin")
            }

            HStack(spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Screen Outer Margin: \(Int(snapSettings.settings.outerMargin)) pt")
                        .font(.caption)
                    Slider(
                        value: Binding(
                            get: { Double(snapSettings.settings.outerMargin) },
                            set: { val in snapSettings.adjust { $0.outerMargin = val } }
                        ),
                        in: 0...40,
                        step: 2
                    )
                    .accessibilityLabel("Screen outer margin")
                    .accessibilityValue("\(Int(snapSettings.settings.outerMargin)) points")
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Window Inner Gap: \(Int(snapSettings.settings.innerGap)) pt")
                        .font(.caption)
                    Slider(
                        value: Binding(
                            get: { Double(snapSettings.settings.innerGap) },
                            set: { val in snapSettings.adjust { $0.innerGap = val } }
                        ),
                        in: 0...40,
                        step: 2
                    )
                    .accessibilityLabel("Window inner gap")
                    .accessibilityValue("\(Int(snapSettings.settings.innerGap)) points")
                }
            }
        }
        .padding(12)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08), lineWidth: 1))
    }

    // MARK: - Custom Snap Layouts Designer Card

    private var customSnapLayoutsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Custom Snap Layouts")
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text("Design custom multi-zone layouts. Drag windows into zones to snap them.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()

                if snapSettings.activeCustomLayoutID != nil {
                    Button("Reset to Edge Snapping") {
                        Task { await snapSettings.setActiveCustomLayout(nil) }
                    }
                    .font(.caption)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            // List of saved custom layouts
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(snapSettings.customLayouts) { layout in
                        CustomLayoutCard(
                            layout: layout,
                            isActive: snapSettings.activeCustomLayoutID == layout.id,
                            onSelect: {
                                Task {
                                    if snapSettings.activeCustomLayoutID == layout.id {
                                        await snapSettings.setActiveCustomLayout(nil)
                                    } else {
                                        await snapSettings.setActiveCustomLayout(layout.id)
                                    }
                                }
                            },
                            onDelete: {
                                Task { await snapSettings.deleteCustomLayout(id: layout.id) }
                            }
                        )
                    }
                }
                .padding(.vertical, 4)
            }

            Divider()

            // Designer: Create custom snap layout
            VStack(alignment: .leading, spacing: 8) {
                Text("Design New Snap Layout")
                    .font(.subheadline.weight(.semibold))

                HStack(spacing: 8) {
                    TextField("Layout name (e.g. Code + Browser + Terminal)", text: $newCustomSnapLayoutName)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel("Custom snap layout name")

                    Picker("Template", selection: $selectedTemplateIndex) {
                        Text("2 Columns (50/50)").tag(0)
                        Text("3 Columns (Equal)").tag(1)
                        Text("Sidebar Left (30/70)").tag(2)
                        Text("Sidebar Right (70/30)").tag(3)
                        Text("4 Quarters (2×2)").tag(4)
                        Text("Focus Center (20/60/20)").tag(5)
                    }
                    .pickerStyle(.menu)
                    .frame(width: 170)

                    Button("Save Layout") {
                        saveNewCustomSnapLayout()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(newCustomSnapLayoutName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                // Interactive live preview of the template being designed
                HStack {
                    Spacer()
                    VStack(spacing: 4) {
                        Text("Layout Preview")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        LayoutZonesMiniPreview(zones: currentTemplateZones())
                            .frame(width: 180, height: 110)
                            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                    }
                    Spacer()
                }
                .padding(.top, 4)
            }

            if let status = snapSettings.statusMessage {
                Text(status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08), lineWidth: 1))
    }

    // MARK: - Menu Bar Declutter Card

    private var menuBarDeclutterCard: some View {
        Group {
            if let reason = menuBar.nativeControlsReason {
                nativeMenuBarCard(reason: reason)
            } else {
                separatorMenuBarCard
            }
        }
        .padding(14)
        .background(Color(nsColor: .controlBackgroundColor))
        .cornerRadius(8)
    }

    /// macOS 27 and later: MacMiter adds nothing to the menu bar, and explains the built-in controls.
    private func nativeMenuBarCard(reason: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Menu Bar Declutter Settings")
                .font(.headline)
            Label(reason, systemImage: "info.circle")
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                menuBarStep(1, "Hide an app's icon: System Settings → Menu Bar → Allow in the Menu Bar, then turn the app off.")
                menuBarStep(2, "Move or remove a system icon: hold ⌘ Command and drag it.")
                menuBarStep(3, "Icons that don't fit move behind the « button. Click it to show them; its VoiceOver name is Show Hidden Menu Bar Items.")
            }
            Text("macOS decides which icons fit, so you can't choose which ones go behind «.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Open Menu Bar Settings…") { menuBar.openMenuBarSettings() }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityHint("Opens System Settings, where you choose which apps show icons in the menu bar")
        }
        .accessibilityElement(children: .contain)
    }

    private func menuBarStep(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(number).")
                .font(.caption.monospacedDigit().weight(.semibold))
                .frame(minWidth: 16, alignment: .trailing)
                .accessibilityHidden(true)
            Text(text)
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Step \(number) of 3: \(text)")
    }

    /// macOS 26 and earlier: MacMiter's own separator and chevron.
    private var separatorMenuBarCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Menu Bar Declutter Settings")
                    .font(.headline)
                    .foregroundStyle(.primary)
                Spacer()
                Button(menuBar.isCollapsed ? "Expand Hidden Icons" : "Collapse Extra Icons") {
                    menuBar.toggle()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Auto-collapse delay: \(menuBar.settings.autoHideSeconds > 0 ? "\(Int(menuBar.settings.autoHideSeconds))s" : "Never")")
                        .font(.subheadline)
                    Spacer()
                }
                Slider(
                    value: Binding(
                        get: { menuBar.settings.autoHideSeconds },
                        set: { val in menuBar.setAutoHideSeconds(val) }
                    ),
                    in: 0...30,
                    step: 1
                )
                .accessibilityLabel("Auto-collapse delay in seconds")
            }

            Toggle(isOn: Binding(
                get: { menuBar.settings.startCollapsedOnLaunch },
                set: { val in menuBar.setStartCollapsedOnLaunch(val) }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Start Collapsed on Launch")
                        .font(.subheadline.weight(.medium))
                    Text("Always hide extra menu bar icons when MacMiter starts.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityLabel("Start collapsed on launch")

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Label("How to arrange hidden icons", systemImage: "questionmark.circle")
                    .font(.subheadline.weight(.medium))
                Text("1. Expand the hidden section using the '<' button or shortcut (⌃⌥B / ⌃⌘H).\n2. Hold ⌘ Command and drag menu bar icons to the left of the '|' separator to hide them.\n3. Icons to the right of the separator will always remain visible.\n4. Click '>' to collapse and hide extra icons.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func currentTemplateZones() -> [CustomSnapZone] {
        switch selectedTemplateIndex {
        case 0: return CustomSnapLayout.twoColumnsEqual.zones
        case 1: return CustomSnapLayout.threeColumnsEqual.zones
        case 2: return CustomSnapLayout.leftSidebar.zones
        case 3: return CustomSnapLayout.rightSidebar.zones
        case 4: return CustomSnapLayout.fourQuarters.zones
        case 5: return CustomSnapLayout.focusCenter.zones
        default: return CustomSnapLayout.twoColumnsEqual.zones
        }
    }

    private func saveNewCustomSnapLayout() {
        let name = newCustomSnapLayoutName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        newCustomSnapLayoutName = ""
        let zones = currentTemplateZones().map { zone in
            CustomSnapZone(name: zone.name, normalizedRect: zone.normalizedRect)
        }
        let layout = CustomSnapLayout(name: name, zones: zones)
        Task {
            await snapSettings.saveCustomLayout(layout)
            await snapSettings.setActiveCustomLayout(layout.id)
        }
    }

    // MARK: - Shortcuts Tab

    private var shortcutsTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                headerView(
                    title: "Shortcut Profiles",
                    subtitle: "Choose between Mac-style chords or familiar Windows keyboard shortcuts. Reversible at any time."
                )

                profilePickerCards

                keySymbolLegend

                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("Configured Shortcuts")
                            .font(.headline)
                            .foregroundStyle(.secondary)

                        Spacer()

                        if profiles.hasCustomOverrides {
                            Button("Reset All to Defaults") {
                                stopRecording()
                                Task { await profiles.resetOverrides() }
                            }
                            .font(.caption)
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .accessibilityLabel("Reset all shortcuts for active profile to defaults")
                        }
                    }

                    ForEach(profiles.groupedRows) { group in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(group.group)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .padding(.top, 4)

                            VStack(spacing: 8) {
                                ForEach(group.rows) { row in
                                    ShortcutRowView(
                                        row: row,
                                        isRecording: recordingBindingID == row.id,
                                        onStartRecording: { startRecording(for: row) },
                                        onCancelRecording: { stopRecording() },
                                        onReset: {
                                             stopRecording()
                                             Task { await profiles.clearOverride(for: row.id) }
                                        }
                                    )
                                }
                            }
                        }
                    }

                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "info.circle")
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("While the Window Switcher is open: hold the modifier keys and tap Tab to cycle (add ⇧ Shift to reverse), use ←/→ when unbound, press W to close the selected window, or ⎋ Esc to cancel. Release the modifier keys to focus.")
                            Text("While Clipboard History is open: use ↑/↓ to move selection, ↩ Return to copy the selected item back to the clipboard and close, or ⎋ Esc to dismiss.")
                            Text("'Restore previous size' applies only to windows that were previously snapped during the current session.")
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.top, 4)
                }
            }
        }
    }

    private func startRecording(for row: ProfileViewModel.Row) {
        stopRecording()
        recordingBindingID = row.id
        localEventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == UInt16(KeyCode.escape) {
                DispatchQueue.main.async {
                    self.stopRecording()
                }
                return nil
            }

            var mods = ModifierSet()
            if event.modifierFlags.contains(.control) { mods.insert(.control) }
            if event.modifierFlags.contains(.option) { mods.insert(.option) }
            if event.modifierFlags.contains(.shift) { mods.insert(.shift) }
            if event.modifierFlags.contains(.command) { mods.insert(.command) }

            let chord = KeyChord(keyCode: UInt32(event.keyCode), modifiers: mods)
            DispatchQueue.main.async {
                self.stopRecording()
                Task {
                    _ = await self.profiles.setOverride(chord, for: row.id)
                }
            }
            return nil
        }
    }

    private func stopRecording() {
        if let monitor = localEventMonitor {
            NSEvent.removeMonitor(monitor)
            localEventMonitor = nil
        }
        recordingBindingID = nil
    }

    private var keySymbolLegend: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Key Symbols")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), spacing: 8)], alignment: .leading, spacing: 6) {
                keyLegendItem("⌃", name: "Control")
                keyLegendItem("⌥", name: "Option (Alt)")
                keyLegendItem("⇧", name: "Shift")
                keyLegendItem("⌘", name: "Command")
                keyLegendItem("⇥", name: "Tab")
                keyLegendItem("↩", name: "Return")
                keyLegendItem("⌫", name: "Delete")
                keyLegendItem("⎋", name: "Escape")
            }
        }
        .padding(12)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08), lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Keyboard symbol legend")
    }

    private func keyLegendItem(_ symbol: String, name: String) -> some View {
        HStack(spacing: 6) {
            KeycapView(chord: symbol)
            Text(name)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    private var profilePickerCards: some View {
        HStack(spacing: 12) {
            ForEach(ProfileID.allCases, id: \.self) { profile in
                ProfileCardView(
                    profile: profile,
                    isSelected: profiles.active == profile,
                    onSelect: {
                        stopRecording()
                        Task { await profiles.select(profile) }
                    }
                )
            }
        }
    }

    // MARK: - Permissions Tab

    private var permissionsTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                headerView(
                    title: "Privacy & Permissions",
                    subtitle: "MacMiter requires standard macOS permissions to inspect and manage windows. Window contents are never read or transmitted."
                )

                VStack(spacing: 12) {
                    ForEach(model.permissionRows) { row in
                        PermissionCardView(
                            row: row,
                            onRequest: { Task { await model.requestAccess(row.id) } },
                            onOpenSettings: {
                                NSWorkspace.shared.open(row.id.settingsURL)
                                model.watchForPermissionChanges()
                            }
                        )
                    }
                }
            }
        }
        .onAppear {
            Task { await model.permissionsMayHaveChanged() }
        }
    }

    // MARK: - Experimental Tab

    private var experimentalTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                headerView(
                    title: "Experimental Features",
                    subtitle: "These features explore advanced OS integrations and remain observation-only by default."
                )

                ForEach(model.rows.filter { $0.id.isExperimental }) { row in
                    VStack(alignment: .leading, spacing: 12) {
                        ModuleCardView(row: row, onToggle: { newValue in
                            Task { await model.setEnabled(row.id, newValue) }
                        })

                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "info.circle")
                                .foregroundStyle(.secondary)
                            Text("If an experimental feature ever causes unexpected behavior, use the 'Emergency Stop: Dock Lock' menu item in the menu bar to immediately disengage and reset it.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(10)
                        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
        }
    }

    private var clipboardControlsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: Binding(
                get: { persistClipboardToDisk },
                set: { newValue in
                    persistClipboardToDisk = newValue
                    Task {
                        await clipboard.setPersistToDisk(newValue)
                        clipboardPrivacy = await clipboard.privacyStatus()
                    }
                }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Save clipboard history between launches")
                        .font(.subheadline.weight(.medium))
                    Text("Off by default. Turning this on saves copied text in a local JSON file. Use Clear All Including Pins to remove any older disk history.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityLabel("Save clipboard history between launches")

            Picker("Unpinned retention", selection: Binding(get: { clipboardRetention }, set: { retention in
                Task {
                    do {
                        try await clipboard.setRetention(retention)
                        clipboardRetention = retention
                        clipboardPrivacyError = nil
                    } catch { clipboardPrivacyError = "MacMiter couldn’t save the retention setting." }
                    clipboardPrivacy = await clipboard.privacyStatus()
                }
            })) {
                Text("Never Expire").tag(ClipboardRetention.never)
                Text("24 Hours").tag(ClipboardRetention.oneDay)
                Text("7 Days").tag(ClipboardRetention.sevenDays)
            }
            if let clipboardPrivacyError {
                Text(clipboardPrivacyError).font(.caption).foregroundStyle(.secondary)
            }
            if clipboardPrivacy?.diskDeletionPending == true {
                HStack {
                    Text("Some saved history could not be deleted.")
                    Button("Retry Deletion") {
                        Task {
                            await clipboard.retryHistoryDeletion()
                            clipboardPrivacy = await clipboard.privacyStatus()
                        }
                    }
                }
                .font(.caption)
            } else if clipboardPrivacy?.diskWriteFailed == true {
                Text("Clipboard changes could not be saved.").font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Clear All Including Pins…", role: .destructive) { confirmingClipboardClear = true }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            .confirmationDialog("Clear All Clipboard History?", isPresented: $confirmingClipboardClear, titleVisibility: .visible) {
                Button("Clear All Including Pins", role: .destructive) {
                    Task {
                        await clipboard.clearAll()
                        clipboardPrivacy = await clipboard.privacyStatus()
                    }
                }
            } message: {
                Text("MacMiter history will be removed. This does not change the system clipboard or remove external backups.")
            }
        }
        .padding(12)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08), lineWidth: 1))
    }

    private var workspaceLayoutsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                TextField("Layout name (e.g. Coding)", text: $newLayoutName)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("New workspace layout name")
                    .onSubmit { saveNewLayout() }

                Button("Save Current") {
                    saveNewLayout()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(newLayoutName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel("Save current window layout")
            }

            Toggle("Include window titles in this save (optional)", isOn: $saveWorkspaceTitles)
                .font(.caption)

            if layouts.layouts.isEmpty {
                Text("No saved layouts yet. Arrange your windows and save a layout.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 6) {
                    ForEach(layouts.layouts) { layout in
                        HStack(spacing: 8) {
                            if renamingLayoutID == layout.id {
                                TextField("Layout name", text: $renameDraft)
                                    .textFieldStyle(.roundedBorder)
                                    .accessibilityLabel("Rename workspace layout")
                                    .onSubmit { commitRename(for: layout.id) }

                                Button("Save") {
                                    commitRename(for: layout.id)
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                                .disabled(renameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                                Button("Cancel") {
                                    renamingLayoutID = nil
                                    renameDraft = ""
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            } else {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(layout.name)
                                        .font(.subheadline.weight(.medium))
                                    Text("\(layout.frames.count) window\(layout.frames.count == 1 ? "" : "s")")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }

                                Spacer()

                                Button("Preview Restore…") {
                                    layouts.prepareRestore(layout)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .accessibilityLabel("Restore layout \(layout.name)")

                                Button {
                                    renamingLayoutID = layout.id
                                    renameDraft = layout.name
                                } label: {
                                    Image(systemName: "pencil")
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .accessibilityLabel("Rename layout \(layout.name)")

                                Button(role: .destructive) {
                                    Task { await layouts.deleteLayout(id: layout.id) }
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .accessibilityLabel("Delete layout \(layout.name)")
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }

            if let status = layouts.statusMessage {
                Text(status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08), lineWidth: 1))
    }

    private func saveNewLayout() {
        let name = newLayoutName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        newLayoutName = ""
        let includeTitles = saveWorkspaceTitles
        saveWorkspaceTitles = false
        Task { await layouts.captureCurrentLayout(name: name, includeTitles: includeTitles) }
    }

    private func commitRename(for id: UUID) {
        let name = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        renamingLayoutID = nil
        renameDraft = ""
        Task { await layouts.renameLayout(id: id, name: name) }
    }

    // MARK: - Helpers

    private func headerView(title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.title3.weight(.bold))
            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(.bottom, 4)
    }
}

/// Mini layout zones diagram for cards and previews.
struct LayoutZonesMiniPreview: View {
    let zones: [CustomSnapZone]

    var body: some View {
        Canvas { context, size in
            let bounds = CGRect(origin: .zero, size: size)
            context.fill(Path(bounds), with: .color(.black.opacity(0.04)))
            for zone in zones {
                let rect = zone.normalizedRect
                let width = max(4, rect.width * size.width - 2)
                let height = max(4, rect.height * size.height - 2)
                let frame = CGRect(x: rect.midX * size.width - width / 2,
                                   y: rect.midY * size.height - height / 2,
                                   width: width, height: height)
                let shape = Path(roundedRect: frame, cornerRadius: 3)
                context.fill(shape, with: .color(Color.accentColor.opacity(0.2)))
                context.stroke(shape, with: .color(Color.accentColor.opacity(0.6)), lineWidth: 1)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .accessibilityHidden(true)
    }
}

/// Card representing a single custom snap layout with preview and active action.
struct CustomLayoutCard: View {
    let layout: CustomSnapLayout
    let isActive: Bool
    let onSelect: () -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .center, spacing: 6) {
            LayoutZonesMiniPreview(zones: layout.zones)
                .frame(width: 90, height: 60)

            Text(layout.name)
                .font(.caption.weight(.medium))
                .lineLimit(1)
                .frame(maxWidth: 90)

            HStack(spacing: 4) {
                if isActive {
                    Button("Active") {
                        onSelect()
                    }
                    .font(.caption2.weight(.bold))
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                    .accessibilityLabel("\(layout.name), active layout")
                } else {
                    Button("Use") {
                        onSelect()
                    }
                    .font(.caption2.weight(.regular))
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .accessibilityLabel("Use \(layout.name) layout")
                }

                if !CustomSnapLayout.defaultPresets.contains(where: { $0.id == layout.id }) {
                    Button(role: .destructive) {
                        onDelete()
                    } label: {
                        Image(systemName: "trash")
                            .font(.caption2)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .accessibilityLabel("Delete \(layout.name) layout")
                }
            }
        }
        .padding(8)
        .background(
            Color(nsColor: .controlBackgroundColor),
            in: RoundedRectangle(cornerRadius: 8)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(isActive ? Color.accentColor : Color.primary.opacity(0.08), lineWidth: isActive ? 2 : 1)
        )
    }
}

// MARK: - Extracted Component Views

private struct ModuleCardView: View {
    let row: ModulesViewModel.Row
    let onToggle: (Bool) -> Void

    private var stateDotColor: Color {
        row.state == .running ? Color.green : Color.orange
    }

    var body: some View {
        let binding = Binding(
            get: { row.isEnabled },
            set: { onToggle($0) }
        )

        HStack(alignment: .top, spacing: 14) {
            FeatureIcon(row.id.artwork, size: 37)
                .opacity(row.isEnabled ? 1 : 0.68)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(row.id.title)
                        .font(.headline)
                    if row.id.isDeferred {
                        Text("Deferred")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.secondary.opacity(0.12), in: Capsule())
                    }
                    Spacer()
                    Toggle(row.id.title, isOn: binding)
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .accessibilityLabel(row.id.title)
                        .disabled(row.state == .unavailable)
                }

                Text(row.id.summary)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.top, 1)
                    Text(row.id.howToUse)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
                .padding(.top, 2)

                if row.isEnabled {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(stateDotColor)
                            .frame(width: 6, height: 6)
                        Text(row.capability.reason)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, 2)
                }
            }
        }
        .padding(14)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.08), lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(row.id.title)
        .accessibilityValue(row.capability.reason)
        .accessibilityHint(row.id.summary)
    }
}

private struct ProfileCardView: View {
    let profile: ProfileID
    let isSelected: Bool
    let onSelect: () -> Void

    private var iconName: String {
        profile == .nativeMacPlus ? "command" : "square.fill.and.line.vertical.and.square"
    }

    private var iconColor: Color {
        isSelected ? Color.accentColor : Color.secondary
    }

    private var cardBackground: Color {
        isSelected ? Color.accentColor.opacity(0.1) : Color(nsColor: .controlBackgroundColor)
    }

    private var strokeColor: Color {
        isSelected ? Color.accentColor : Color.primary.opacity(0.08)
    }

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: iconName)
                        .font(.headline)
                        .foregroundStyle(iconColor)

                    Text(profile.displayName)
                        .font(.headline)
                        .foregroundStyle(.primary)

                    Spacer()

                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(Color.accentColor)
                    }
                }

                Text(profile.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 90, alignment: .topLeading)
            .background(cardBackground, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(strokeColor, lineWidth: isSelected ? 1.5 : 1))
        }
        .buttonStyle(.plain)
    }
}

private struct ShortcutRowView: View {
    let row: ProfileViewModel.Row
    let isRecording: Bool
    let onStartRecording: () -> Void
    let onCancelRecording: () -> Void
    let onReset: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(row.label)
                        .font(.body.weight(.medium))

                    if row.isCustom {
                        Text("Custom")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color.secondary.opacity(0.12), in: Capsule())
                    }
                }

                Text(row.id.explanation)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    statusPill(text: row.status, isProblem: row.isProblem)

                    if let err = row.errorMessage {
                        HStack(spacing: 3) {
                            Image(systemName: "exclamationmark.circle.fill")
                                .font(.caption2)
                                .foregroundStyle(.red)
                            Text(err)
                                .font(.caption2)
                                .foregroundStyle(.red)
                        }
                    }
                }
            }

            Spacer(minLength: 12)

            if isRecording {
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(Color.accentColor)
                            .frame(width: 6, height: 6)
                        Text("Press keys...")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(Color.accentColor)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.accentColor, lineWidth: 1))

                    Button("Cancel", action: onCancelRecording)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .accessibilityLabel("Cancel shortcut recording")
                }
            } else {
                HStack(spacing: 8) {
                    if row.isCustom {
                        Button(action: onReset) {
                            Image(systemName: "arrow.counterclockwise")
                                .font(.caption)
                        }
                        .buttonStyle(.plain)
                        .padding(6)
                        .background(Color.secondary.opacity(0.1), in: Circle())
                        .help("Reset to default (\(row.defaultChordDisplay))")
                        .accessibilityLabel("Reset \(row.label) to default \(KeycapView.spokenDescription(for: row.defaultChordDisplay))")
                    }

                    Button(action: onStartRecording) {
                        KeycapView(chord: row.chord, prominent: true)
                    }
                    .buttonStyle(.plain)
                    .help("Click to record a new shortcut")
                    .accessibilityLabel("Record shortcut for \(row.label). Current: \(KeycapView.spokenDescription(for: row.chord))")
                    .accessibilityHint("\(row.id.explanation) Click to change this keyboard shortcut.")
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.08), lineWidth: 1))
        .accessibilityElement(children: .contain)
    }

    private func statusPill(text: String, isProblem: Bool) -> some View {
        let isActive = text == "Active"
        let color: Color = isProblem ? .red : (isActive ? .green : .secondary)

        return HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 5, height: 5)
            Text(text)
                .font(.caption2)
                .foregroundStyle(color)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(color.opacity(0.1), in: Capsule())
    }
}

private struct PermissionCardView: View {
    let row: ModulesViewModel.PermissionRow
    let onRequest: () -> Void
    let onOpenSettings: () -> Void

    private var isGranted: Bool {
        row.status == .granted
    }

    private var statusColor: Color {
        isGranted ? Color.green : Color.orange
    }

    private var statusText: String {
        isGranted ? "Access Granted" : "Permission Required"
    }

    private var statusIcon: String {
        isGranted ? "checkmark.circle.fill" : "exclamationmark.circle.fill"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: row.id.systemImage)
                    .font(.title2)
                    .foregroundStyle(statusColor)
                    .frame(width: 32, height: 32)
                    .background(statusColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))

                VStack(alignment: .leading, spacing: 2) {
                    Text(row.id.displayName)
                        .font(.headline)
                    Text(statusText)
                        .font(.caption)
                        .foregroundStyle(statusColor)
                }

                Spacer()

                Image(systemName: statusIcon)
                    .foregroundStyle(statusColor)
                    .font(.title3)
            }

            Text(row.id.purpose)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            DisclosureGroup("What MacMiter uses this for") {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(row.id.usage.uses, id: \.self) { item in
                        Label(item, systemImage: "checkmark")
                            .font(.caption)
                    }
                    ForEach(row.id.usage.doesNotUse, id: \.self) { item in
                        Label("Not used: \(item)", systemImage: "xmark")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .labelStyle(.titleAndIcon)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
            }
            .font(.caption)

            let steps = row.id.setupSteps()
            if !isGranted, !steps.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("macOS asks you to add MacMiter yourself")
                        .font(.caption.weight(.semibold))
                    ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("\(index + 1).")
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .frame(minWidth: 16, alignment: .trailing)
                                .accessibilityHidden(true)
                            Text(step)
                                .font(.caption)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("Step \(index + 1) of \(steps.count): \(step)")
                    }
                    if let note = row.id.limitedAccessNote() {
                        Text(note)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 2)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Steps to add MacMiter in System Settings")
            }

            if row.id == .screenRecording {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "info.circle")
                        .foregroundStyle(.secondary)
                    Text("macOS caches Screen Recording permissions per process. If you just granted access in System Settings, restart MacMiter for window thumbnails to activate.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }

            if !isGranted {
                HStack(spacing: 10) {
                    Button(row.id.isAddedManually() ? "Add MacMiter…" : "Request Access", action: onRequest)
                        .buttonStyle(.borderedProminent)
                        .accessibilityHint(row.id.isAddedManually()
                            ? "Opens \(row.id.settingsPaneName()) in System Settings"
                            : "Asks macOS for \(row.id.displayName) permission")

                    Button("Open System Settings", action: onOpenSettings)
                        .buttonStyle(.bordered)
                }
                .padding(.top, 4)
            }
        }
        .padding(14)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.08), lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(row.id.displayName) permission")
        .accessibilityValue(isGranted ? "Allowed" : "Not allowed")
    }
}
