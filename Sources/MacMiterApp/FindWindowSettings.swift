import AppKit
import MacMiterCore
import Observation
import SwiftUI
import UniformTypeIdentifiers

@MainActor @Observable
final class FindWindowPreferences {
    private let store: FileSwitcherPreferencesStore?
    private(set) var value = SwitcherPreferences()
    private(set) var message: String?
    private(set) var canEdit = false

    init(store: FileSwitcherPreferencesStore?) {
        self.store = store
        do {
            guard let store else { throw CocoaError(.fileWriteNoPermission) }
            value = try store.load()
            canEdit = true
        } catch {
            message = "MacMiter couldn’t load Find Window exclusions. The existing settings file was not changed."
        }
    }

    func addApplication() async {
        guard canEdit else { return }
        let panel = NSOpenPanel()
        panel.title = "Exclude an App from Find Window"
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(filePath: "/Applications", directoryHint: .isDirectory)
        guard await ForegroundDialogs.chooseFile(panel) == .OK, let url = panel.url else { return }
        guard url.isFileURL, url.pathExtension.lowercased() == "app", let id = Bundle(url: url)?.bundleIdentifier else {
            message = "Choose an installed Mac application."
            return
        }
        apply(value.excludedBundles.union([id]))
    }

    func remove(_ id: String) { apply(value.excludedBundles.subtracting([id])) }

    private func apply(_ bundles: Set<String>) {
        guard canEdit, let store else { return }
        let candidate = SwitcherPreferences(excludedBundles: bundles)
        guard candidate.excludedBundles.count == Set(bundles.map { $0.lowercased() }).count else {
            message = "That application can’t be added, or the exclusions list is full."
            return
        }
        do {
            try store.save(candidate)
            value = candidate
            message = nil
        } catch {
            message = "MacMiter couldn’t save the exclusions. Your previous selections are unchanged."
        }
    }
}

struct FindWindowSettings: View {
    let preferences: FindWindowPreferences

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Find Window Exclusions").font(.headline)
            Text("Excluded apps are hidden in every Find Window scope. The hold-to-cycle switcher is unchanged.")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(preferences.value.excludedBundles.sorted(), id: \.self) { id in
                let name = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
                    .map { FileManager.default.displayName(atPath: $0.path) } ?? id
                HStack {
                    Text(name)
                    Spacer()
                    Button("Remove") { preferences.remove(id) }
                        .accessibilityLabel("Remove \(name) from Find Window exclusions")
                }
            }
            Button("Exclude App…") { Task { await preferences.addApplication() } }
                .disabled(!preferences.canEdit)
            if let message = preferences.message {
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.background, in: RoundedRectangle(cornerRadius: 10))
    }
}
