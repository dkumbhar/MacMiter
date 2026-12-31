import MacMiterCore
import Observation

/// Main-actor bridge between the core actors and SwiftUI. UI reacts to published state only.
@MainActor
@Observable
final class ModulesViewModel {
    struct Row: Identifiable, Equatable {
        let id: FeatureID
        var isEnabled: Bool
        var state: ModuleState
        var capability: CapabilityStatus
    }

    struct PermissionRow: Identifiable, Equatable {
        let id: PermissionKind
        var status: PermissionStatus
    }

    private(set) var rows: [Row] = FeatureID.allCases.map {
        Row(id: $0, isEnabled: false, state: .unavailable,
            capability: CapabilityStatus(kind: .disabled, reason: "Starting…"))
    }
    private(set) var permissionRows: [PermissionRow] = PermissionKind.allCases.map {
        PermissionRow(id: $0, status: .notGranted)
    }
    var hasMissingPermissions: Bool {
        permissionRows.contains { $0.status != .granted }
    }
    private(set) var errorMessage: String?

    private let manager: ModuleManager
    private let permissions: PermissionService
    private let capabilities: CapabilityRegistry
    private var updatesTask: Task<Void, Never>?
    private var permUpdatesTask: Task<Void, Never>?
    /// Short re-check after sending the user to System Settings. One at a time; cancelled on dismissal.
    private var settingsWatchTask: Task<Void, Never>?

    init(manager: ModuleManager, permissions: PermissionService, capabilities: CapabilityRegistry) {
        self.manager = manager
        self.permissions = permissions
        self.capabilities = capabilities
    }

    func start() async {
        // Subscribe first so no update between bootstrap and the first refresh is missed.
        let updates = await manager.updates()
        let permUpdates = await permissions.events()
        updatesTask = Task { [weak self] in
            for await _ in updates { await self?.refresh() }
        }
        permUpdatesTask = Task { [weak self] in
            for await _ in permUpdates { await self?.refresh() }
        }
        await manager.bootstrap()
        await permissions.startMonitoring()
        await refresh()
    }

    func setEnabled(_ id: FeatureID, _ enabled: Bool) async {
        do {
            try await manager.setEnabled(id, enabled)
            errorMessage = nil
        } catch {
            errorMessage = "Your change is active, but it could not be saved."
        }
        await refresh()
    }

    /// User tapped "Request Access". The only place a system permission prompt is triggered.
    func requestAccess(_ kind: PermissionKind) async {
        await permissions.requestAccess(kind)
        await permissions.refresh()
        await refresh()
    }

    /// Called when the app becomes active again, e.g. after the user changed System Settings.
    func permissionsMayHaveChanged() async {
        await permissions.refresh()
        await refresh()
    }

    /// Re-checks permissions every `interval` for `checks` rounds after the user opens System Settings, so a
    /// grant shows up without waiting for the background poll. Starting again replaces the previous watch.
    func watchForPermissionChanges(checks: Int = 15, interval: Duration = .seconds(1)) {
        settingsWatchTask?.cancel()
        settingsWatchTask = Task { [weak self] in
            for _ in 0..<checks {
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled, let self else { return }
                await self.permissionsMayHaveChanged()
            }
        }
    }

    func stopWatchingForPermissionChanges() {
        settingsWatchTask?.cancel()
        settingsWatchTask = nil
    }

    var isWatchingForPermissionChanges: Bool { settingsWatchTask != nil && settingsWatchTask?.isCancelled == false }

    func shutdown() async {
        stopWatchingForPermissionChanges()
        updatesTask?.cancel()
        permUpdatesTask?.cancel()
        await permissions.stopMonitoring()
        await manager.shutdown()
    }

    private func refresh() async {
        var updated: [Row] = []
        for id in FeatureID.allCases {
            updated.append(Row(
                id: id,
                isEnabled: await manager.isEnabled(id),
                state: await manager.state(for: id),
                capability: await capabilities.status(for: id)
            ))
        }
        rows = updated
        var perms: [PermissionRow] = []
        for kind in PermissionKind.allCases {
            perms.append(PermissionRow(id: kind, status: await permissions.status(for: kind)))
        }
        permissionRows = perms
    }
}
