/// Identifies a user-toggleable MVP module (see PRODUCT_SPEC.md, groups F03-F07).
public enum FeatureID: String, Codable, CaseIterable, Sendable, Hashable {
    case windowSwitcher
    case snapping
    case previews
    case clipboardHistory
    case menuBarDeclutter
    case finderEnhancements
    case workspaceLayouts
    /// Experimental Dock lock (F07). Off by default until physical testing shows safe behavior.
    case dockLock

    /// Experimental features are never enabled by default.
    public var isExperimental: Bool { self == .dockLock }

    /// Deferred modules are stubs awaiting a future permission/scope approval.
    /// They are off by default but are not experimental.
    public var isDeferred: Bool {
        switch self {
        case .finderEnhancements: true
        default: false
        }
    }

    /// Whether a fresh install enables this module: working, authorized modules only.
    public var isEnabledByDefault: Bool { !isExperimental && !isDeferred }
}
