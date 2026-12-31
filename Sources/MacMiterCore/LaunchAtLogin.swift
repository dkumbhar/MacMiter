import Foundation
import Observation
import ServiceManagement

package enum LaunchAtLoginStatus: Equatable, Sendable {
    case off, enabled, approvalRequired, unavailable
}

@MainActor
package protocol LoginItemManaging {
    var status: LaunchAtLoginStatus { get }
    func register() throws
    func unregister() throws
    func openSettings()
}

/// Registers only MacMiter itself, never a helper, and only after an explicit user action.
@MainActor
package struct SystemLoginItemManager: LoginItemManaging {
    package init() {}

    private var canRegister: Bool {
        Bundle.main.bundleURL.pathExtension.lowercased() == "app" && Bundle.main.bundleIdentifier == ApplicationIdentity.bundleIdentifier
    }

    package var status: LaunchAtLoginStatus {
        guard canRegister else { return .unavailable }
        switch SMAppService.mainApp.status {
        case .notRegistered: return .off
        case .enabled: return .enabled
        case .requiresApproval: return .approvalRequired
        case .notFound: return .unavailable
        @unknown default: return .unavailable
        }
    }

    package func register() throws {
        guard canRegister else { throw CocoaError(.fileNoSuchFile) }
        try SMAppService.mainApp.register()
    }

    package func unregister() throws {
        guard canRegister else { throw CocoaError(.fileNoSuchFile) }
        try SMAppService.mainApp.unregister()
    }

    package func openSettings() { SMAppService.openSystemSettingsLoginItems() }
}

@MainActor @Observable
package final class LaunchAtLoginModel {
    private let manager: any LoginItemManaging
    package private(set) var status: LaunchAtLoginStatus
    package private(set) var errorMessage: String?

    package init(manager: any LoginItemManaging) {
        self.manager = manager
        self.status = manager.status
    }

    package var isRequested: Bool { status == .enabled || status == .approvalRequired }

    package func refresh() {
        let current = manager.status
        if status != current { errorMessage = nil }
        status = current
    }

    package func setEnabled(_ enabled: Bool) {
        refresh()
        guard status != .unavailable, enabled != isRequested else { return }
        do {
            if enabled { try manager.register() } else { try manager.unregister() }
            refresh()
            errorMessage = nil
            // macOS has no in-app approval dialog for login items. When it needs the user's approval, take
            // them straight to Login Items in response to this click, instead of making them find the pane.
            if enabled, status == .approvalRequired { manager.openSettings() }
        } catch {
            refresh()
            errorMessage = enabled ? "Couldn’t add MacMiter to Login Items." : "Couldn’t remove MacMiter from Login Items."
        }
    }

    package func openSettings() { manager.openSettings() }
}
