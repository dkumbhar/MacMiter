import AppKit
import MacMiterCore
import Observation
import SwiftUI
import UniformTypeIdentifiers

@MainActor @Observable
final class SettingsBackupModel {
    private let service: SettingsBackupCoordinator
    private(set) var document: PortableSettings?
    private(set) var plan: SettingsImportPlan?
    private(set) var phase: BackupPhase?
    private(set) var message: String?
    private(set) var startupBlocked = false
    var selected = Set(BackupSection.allCases)

    init(service: SettingsBackupCoordinator) { self.service = service }

    func exportFile() async {
        do {
            let data = try service.makeExport()
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.json]
            panel.nameFieldStringValue = "MacMiter Settings.json"
            guard await ForegroundDialogs.chooseFile(panel) == .OK, let url = panel.url, url.isFileURL else { return }
            try data.write(to: url, options: .atomic)
            message = "Settings exported."
        } catch { message = "Couldn’t export: \(error.localizedDescription)" }
    }

    func importFile() async {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard await ForegroundDialogs.chooseFile(panel) == .OK, let url = panel.url, url.isFileURL else { return }
        do {
            guard let data = try SystemBackupDisk().read(url, maxBytes: 1_048_576) else { throw SettingsBackupError.invalidFormat }
            let incoming = try PortableSettings.decode(data)
            document = incoming
            selected = Set(BackupSection.allCases)
            prepare()
        } catch {
            document = nil; plan = nil
            message = "Couldn’t read the backup: \(error.localizedDescription)"
        }
    }

    func prepare() {
        guard let document else { return }
        do {
            plan = try service.preview(document, sections: selected)
            message = plan?.sections.isEmpty == true ? "No differences in the selected sections." :
                "The current profile and module toggles will not change. macOS may still reject a shortcut at launch."
        } catch {
            plan = nil
            message = "Couldn’t prepare the selected sections: \(error.localizedDescription)"
        }
    }

    func queue() {
        guard let plan else { return }
        do {
            try service.stage(plan)
            document = nil; self.plan = nil; phase = .queued
            message = "Import staged. Quit and reopen MacMiter to apply it."
        } catch { message = "Couldn’t stage the import: \(error.localizedDescription)" }
    }

    func cancelReview() { document = nil; plan = nil; message = nil }

    func cancelQueued() {
        do { try service.cancelQueued(); phase = try service.phase(); message = "Pending import canceled." }
        catch { message = "Couldn’t cancel: \(error.localizedDescription)" }
    }

    func queueUndo() {
        do {
            try service.queuePreviousSettings()
            phase = .queued
            message = "Restore staged. Quit and reopen MacMiter to apply it."
        } catch { message = "Couldn’t stage the restore: \(error.localizedDescription)" }
    }

    func beginStartup() -> SettingsImportTicket? {
        do {
            let previous = try service.phase()
            let ticket = try service.beginStartup()
            phase = try service.phase()
            if previous == .applying, phase == .reverted {
                message = "An interrupted import was rolled back before services started."
            }
            return ticket
        } catch {
            phase = try? service.phase()
            startupBlocked = phase == .applying || (error as? SettingsBackupError) == .recoveryRequired
            message = "Import not applied: \(error.localizedDescription)"
            return nil
        }
    }

    func completeStartup(_ ticket: SettingsImportTicket) -> Bool {
        do {
            try service.complete(ticket); phase = .applied
            message = "Settings applied. The previous settings can be restored from this page."
            return true
        } catch { return false }
    }

    func rollBackStartup(_ ticket: SettingsImportTicket, shortcutConflict: Bool) -> Bool {
        do {
            try service.rollBack(ticket); phase = .reverted
            message = shortcutConflict ? "macOS rejected an imported shortcut. The previous settings were restored." :
                "The import couldn’t be committed. The previous settings were restored."
            return true
        } catch {
            startupBlocked = true
            message = "Recovery is incomplete. Window modules are stopped, and the local recovery journal was retained."
            return false
        }
    }
}

struct SettingsBackupCard: View {
    @Bindable var model: SettingsBackupModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            FeatureLabel("Settings Backup and Import", .settingsBackup, size: 26).font(.headline)
            Text("Includes shortcut overrides, snap geometry and snap templates only. Template names can contain text you entered. Clipboard history, workspace layouts and display identities are excluded.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Export Settings…") { Task { await model.exportFile() } }
                    .disabled(model.startupBlocked)
                Button("Import Settings…") { Task { await model.importFile() } }
                    .disabled(model.phase == .queued || model.startupBlocked)
                if model.phase == .queued { Button("Cancel Pending Import") { model.cancelQueued() } }
                if model.phase == .applied { Button("Restore Previous Settings…") { showingRestore = true } }
            }
            if let doc = model.document {
                Divider()
                Text("Review sections to replace on next launch").font(.subheadline.weight(.semibold))
                section(.shortcuts, "Shortcut overrides (\(doc.shortcuts.count))")
                section(.geometry, "Snap geometry")
                section(.templates, "Snap templates (\(doc.templates.count))")
                HStack {
                    Button("Cancel Review") { model.cancelReview() }
                    Button("Apply on Next Launch") { model.queue() }.buttonStyle(.borderedProminent)
                        .disabled(model.plan?.sections.isEmpty != false)
                }
            }
            if let message = model.message { Text(message).font(.caption).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.background, in: RoundedRectangle(cornerRadius: 10))
        .confirmationDialog("Restore the settings from before the last import?", isPresented: $showingRestore, titleVisibility: .visible) {
            Button("Restore on Next Launch") { model.queueUndo() }
        } message: {
            Text("MacMiter will only restore if the imported settings have not changed since they were applied.")
        }
    }

    @State private var showingRestore = false

    private func section(_ section: BackupSection, _ label: String) -> some View {
        Toggle(label, isOn: Binding(get: { model.selected.contains(section) }, set: { enabled in
            if enabled { model.selected.insert(section) } else { model.selected.remove(section) }
            model.prepare()
        }))
    }
}
