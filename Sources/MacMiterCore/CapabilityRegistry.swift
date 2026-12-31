import Foundation

public enum CapabilityKind: Equatable, Sendable {
    case available
    case permissionRequired(PermissionKind)
    case unsupportedOS
    /// Per-app limitation. Reported by the window layer from T04 on; never produced by this registry.
    case unsupportedApp
    case disabled
    case failed
}

public struct CapabilityStatus: Equatable, Sendable {
    public let kind: CapabilityKind
    /// Plain-language explanation suitable for showing to the user.
    public let reason: String

    public init(kind: CapabilityKind, reason: String) {
        self.kind = kind
        self.reason = reason
    }
}

public protocol CapabilityRegistryProtocol: Sendable {
    func status(for feature: FeatureID) async -> CapabilityStatus
}

/// Pure mapping from OS version and module state to a user-facing capability. Permission gating itself
/// lives in `ModuleManager`, so there is one decision point.
public struct CapabilityRegistry: CapabilityRegistryProtocol {
    private let modules: ModuleManager
    private let osVersion: OperatingSystemVersion

    public init(
        modules: ModuleManager,
        osVersion: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion
    ) {
        self.modules = modules
        self.osVersion = osVersion
    }

    public func status(for feature: FeatureID) async -> CapabilityStatus {
        if osVersion.majorVersion < FeatureRequirements.minimumOSMajorVersion {
            return CapabilityStatus(
                kind: .unsupportedOS,
                reason: "Requires macOS \(FeatureRequirements.minimumOSMajorVersion) or later."
            )
        }
        switch await modules.state(for: feature) {
        case .unavailable:
            return CapabilityStatus(kind: .disabled, reason: "Not included in this version yet.")
        case .waitingForPermission(let permission):
            return CapabilityStatus(
                kind: .permissionRequired(permission),
                reason: "\(permission.displayName) access is required. "
                    + "Allow MacMiter in System Settings > Privacy & Security."
            )
        case .failed:
            return CapabilityStatus(
                kind: .failed,
                reason: "This feature could not start. Turn it off and on again to retry."
            )
        case .running:
            return CapabilityStatus(kind: .available, reason: "Ready.")
        case .stopped:
            if await modules.isEnabled(feature) {
                return CapabilityStatus(kind: .available, reason: "Ready.")
            }
            return CapabilityStatus(kind: .disabled, reason: "Turned off in Settings.")
        }
    }
}
