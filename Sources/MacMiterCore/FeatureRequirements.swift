/// What each feature needs from the OS.
public enum FeatureRequirements {
    public static let minimumOSMajorVersion = 14

    /// Hard requirements only. Screen Recording is optional for previews (title/icon fallback), so it is
    /// deliberately absent here.
    public static func permissions(for feature: FeatureID) -> [PermissionKind] {
        switch feature {
        case .clipboardHistory, .menuBarDeclutter, .finderEnhancements:
            return []
        case .windowSwitcher, .snapping, .previews, .dockLock, .workspaceLayouts:
            return [.accessibility]
        }
    }
}
