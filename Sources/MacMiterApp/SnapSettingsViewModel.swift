import Foundation
import MacMiterCore
import Observation

/// Main-actor view model managing snap settings, margins, centering, and custom snap layouts.
@MainActor
@Observable
public final class SnapSettingsViewModel {
    private let settingsStore: any SnapSettingsStore
    private let layoutStore: any CustomSnapLayoutStore

    public var settings: SnapSettings = .defaults
    public var customLayouts: [CustomSnapLayout] = CustomSnapLayout.defaultPresets
    public var activeCustomLayoutID: UUID?
    public var statusMessage: String?
    /// Pending slider write. A drag produces many values; only the last one is saved.
    private var pendingSave: Task<Void, Never>?
    private let saveDelay: Duration

    public init(settingsStore: any SnapSettingsStore, layoutStore: any CustomSnapLayoutStore,
                saveDelay: Duration = .milliseconds(150)) {
        self.settingsStore = settingsStore
        self.layoutStore = layoutStore
        self.saveDelay = saveDelay
    }

    /// Updates the value on screen immediately and saves once the slider settles. Used by the margin, gap,
    /// almost-maximize and centering sliders, which report every intermediate value while dragging.
    public func adjust(_ change: (inout SnapSettings) -> Void) {
        change(&settings)
        pendingSave?.cancel()
        let delay = saveDelay
        pendingSave = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            await self.updateSettings(self.settings)
            self.pendingSave = nil
        }
    }

    /// Saves any slider change still waiting, for example when Settings closes.
    public func flushPendingSave() async {
        guard let pending = pendingSave else { return }
        pending.cancel()
        pendingSave = nil
        await updateSettings(settings)
    }

    var hasPendingSave: Bool { pendingSave != nil }

    public func refresh() async {
        if let loadedSettings = try? settingsStore.load() {
            self.settings = loadedSettings
            self.activeCustomLayoutID = loadedSettings.activeCustomLayoutID
        }
        if let loadedLayouts = try? layoutStore.load() {
            self.customLayouts = loadedLayouts.layouts
            if activeCustomLayoutID == nil {
                self.activeCustomLayoutID = loadedLayouts.activeLayoutID
            }
        }
    }

    /// Saves and reports whether the write succeeded. The in-memory value is kept either way so the UI
    /// does not jump back, but the status message says when it could not be saved.
    @discardableResult
    public func updateSettings(_ newSettings: SnapSettings) async -> Bool {
        self.settings = newSettings
        do {
            try settingsStore.save(newSettings)
            return true
        } catch {
            statusMessage = "Couldn’t save snap settings. Changes apply until MacMiter quits."
            return false
        }
    }

    public func setOuterMargin(_ margin: Double) async {
        settings.outerMargin = margin
        await updateSettings(settings)
    }

    public func setInnerGap(_ gap: Double) async {
        settings.innerGap = gap
        await updateSettings(settings)
    }

    public func setAlmostMaximizeMargin(_ margin: Double) async {
        settings.almostMaximizeMargin = margin
        await updateSettings(settings)
    }

    public func setCenterProportion(_ prop: Double) async {
        settings.centerProportion = prop
        await updateSettings(settings)
    }

    public func setEdgeSnappingEnabled(_ enabled: Bool) async {
        settings.edgeSnappingEnabled = enabled
        await updateSettings(settings)
    }

    public func setActiveCustomLayout(_ id: UUID?) async {
        self.activeCustomLayoutID = id
        settings.activeCustomLayoutID = id
        let settingsSaved = await updateSettings(settings)
        var snapshot = (try? layoutStore.load()) ?? .defaults
        snapshot.activeLayoutID = id
        guard settingsSaved, (try? layoutStore.save(snapshot)) != nil else {
            statusMessage = "Couldn’t save the active layout choice. It applies until MacMiter quits."
            return
        }
        if let id, let layout = customLayouts.first(where: { $0.id == id }) {
            statusMessage = "Activated custom layout \"\(layout.name)\"."
        } else {
            statusMessage = "Custom layout disabled; using standard edge snapping."
        }
    }

    public func saveCustomLayout(_ layout: CustomSnapLayout) async {
        var layouts = customLayouts
        if let index = layouts.firstIndex(where: { $0.id == layout.id }) {
            layouts[index] = layout
        } else {
            layouts.append(layout)
        }
        customLayouts = layouts
        let snapshot = CustomSnapLayoutSnapshot(layouts: layouts, activeLayoutID: activeCustomLayoutID)
        guard (try? layoutStore.save(snapshot)) != nil else {
            statusMessage = "Couldn’t save layout \"\(layout.name)\". It applies until MacMiter quits."
            return
        }
        statusMessage = "Saved layout \"\(layout.name)\"."
    }

    public func deleteCustomLayout(id: UUID) async {
        guard let layout = customLayouts.first(where: { $0.id == id }) else { return }
        customLayouts.removeAll { $0.id == id }
        if activeCustomLayoutID == id {
            activeCustomLayoutID = nil
            settings.activeCustomLayoutID = nil
            await updateSettings(settings)
        }
        let snapshot = CustomSnapLayoutSnapshot(layouts: customLayouts, activeLayoutID: activeCustomLayoutID)
        guard (try? layoutStore.save(snapshot)) != nil else {
            statusMessage = "Couldn’t save the deletion of \"\(layout.name)\". It returns when MacMiter restarts."
            return
        }
        statusMessage = "Deleted layout \"\(layout.name)\"."
    }
}
