import Foundation
import MacMiterCore
import Observation
import SwiftUI

@MainActor @Observable
final class WorkspaceLayoutsViewModel {
    private(set) var layouts: [WorkspaceLayout] = []
    private(set) var statusMessage: String?
    private(set) var restorePreview: WorkspaceRestorePreview?
    private(set) var busy = false
    private(set) var applied = false
    private let service: WorkspaceLayoutService
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var session: UUID?

    init(service: WorkspaceLayoutService) { self.service = service }

    func refresh() async { layouts = await service.layouts() }

    func captureCurrentLayout(name: String, includeTitles: Bool) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            try await service.captureAdaptiveLayout(name: String(trimmed.prefix(120)), includeTitles: includeTitles)
            await refresh()
            statusMessage = "Saved display-aware layout."
        } catch { statusMessage = "No layout was saved. Check that eligible windows are available and settings can be written." }
    }

    func renameLayout(id: UUID, name: String) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        await service.renameLayout(id: id, name: trimmed)
        await refresh()
    }

    func prepareRestore(_ layout: WorkspaceLayout) {
        cancelRestore()
        generate(id: layout.id, displays: [:], windows: [:])
    }

    func chooseDisplay(slot: UUID, target: WorkspaceDisplayChoice) {
        guard let preview = restorePreview, !busy else { return }
        var choices = preview.displayChoices
        choices[slot] = target
        generate(id: preview.layout.id, displays: choices, windows: preview.windowChoices)
    }

    func chooseWindow(row: Int, id: WindowID?) {
        guard let preview = restorePreview, !busy else { return }
        var choices = preview.windowChoices
        choices[row] = id
        generate(id: preview.layout.id, displays: preview.displayChoices, windows: choices)
    }

    private func generate(id: UUID, displays: [UUID: WorkspaceDisplayChoice], windows: [Int: WindowID]) {
        let revision = UUID()
        session = revision
        busy = true
        applied = false
        statusMessage = nil
        task?.cancel()
        task = Task { [weak self, service] in
            let preview = await service.preview(id, displayChoices: displays, windowChoices: windows)
            guard let self, self.session == revision, !Task.isCancelled else { return }
            self.restorePreview = preview
            self.busy = false
            if preview == nil { self.statusMessage = "Restore preview is no longer available." }
        }
    }

    func applyRestore() {
        guard !busy, !applied, let preview = restorePreview, !preview.moves.isEmpty, let revision = session else { return }
        busy = true
        task = Task { [weak self, service] in
            let result = await service.apply(preview)
            guard let self, self.session == revision, !Task.isCancelled else { return }
            self.busy = false
            self.applied = true
            let skipped = preview.rows.count - preview.moves.count
            self.statusMessage = result.map { (skipped > 0 ? "\(skipped) saved entries skipped. " : "") + $0.message }
                ?? "Windows, displays, or the saved layout changed. No changes were applied. Close and preview again."
        }
    }

    func cancelRestore() {
        session = nil
        task?.cancel(); task = nil
        restorePreview = nil
        busy = false; applied = false
    }

    func deleteLayout(id: UUID) async {
        await service.deleteLayout(id: id)
        await refresh()
    }
}

struct WorkspaceRestoreSheet: View {
    let model: WorkspaceLayoutsViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let preview = model.restorePreview {
                FeatureLabel("Preview Restore — \(preview.layout.name)", .displayRestore, size: 25).font(.headline)
                if preview.layout.displaySlots == nil {
                    Text("Legacy layout: this preview uses its saved absolute geometry. Save a new layout for display-aware placement.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(preview.layout.displaySlots ?? []) { slot in
                            Picker(slot.label, selection: Binding(get: { preview.displayChoices[slot.id] ?? .automatic },
                                                                 set: { model.chooseDisplay(slot: slot.id, target: $0) })) {
                                Text("Automatic (same display only)").tag(WorkspaceDisplayChoice.automatic)
                                Text("Skip this display").tag(WorkspaceDisplayChoice.skip)
                                ForEach(Array(preview.displays.enumerated()), id: \.element.id) { index, display in
                                    Text("Display \(index + 1) · \(Int(display.visibleFrame.width))×\(Int(display.visibleFrame.height))")
                                        .tag(WorkspaceDisplayChoice.display(display.id))
                                }
                            }
                        }
                        Divider()
                        ForEach(preview.rows) { row in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(row.name).lineLimit(1)
                                Text(row.status).font(.caption).foregroundStyle(.secondary)
                                if let matched = row.candidates.first(where: { $0.id == row.selected }) {
                                    Text("Matched: \(matched.title ?? "Untitled Window")")
                                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                if !row.candidates.isEmpty {
                                    Picker("Matching window for entry \(row.id + 1)", selection: Binding(
                                        get: { preview.windowChoices[row.id] }, set: { model.chooseWindow(row: row.id, id: $0) }
                                    )) {
                                        Text("Automatic").tag(nil as WindowID?)
                                        ForEach(Array(row.candidates.enumerated()), id: \.element.id) { index, window in
                                            Text("\(index + 1). \(window.title ?? "Untitled Window")").tag(Optional(window.id))
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.trailing, 8)
                }
                .disabled(model.busy || model.applied)
                if let status = model.statusMessage { Text(status).font(.callout).foregroundStyle(.secondary) }
                HStack {
                    Spacer()
                    Button(model.applied ? "Close" : "Cancel") { model.cancelRestore() }.keyboardShortcut(.cancelAction)
                    if !model.applied {
                        Button("Restore \(preview.moves.count) Windows") { model.applyRestore() }
                            .keyboardShortcut(.defaultAction)
                            .disabled(model.busy || preview.moves.isEmpty)
                    }
                }
            }
        }
        .padding(18)
        .frame(width: 570, height: 495, alignment: .topLeading)
    }
}
